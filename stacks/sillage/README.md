# sillage

A fragrance catalog, personal shelf, wear log and blind-tasting app for two
people, used almost entirely from an iPhone as an installed PWA. Django on
SQLite, one container. Source and image: `github.com/<owner>/sillage`,
`ghcr.io/<owner>/sillage`; the design is that repo's `docs/Sillage v1 spec.md`.

- URL: `https://sillage.<PUBLIC_DOMAIN>` (gated vhost, LAN and tailnet only)
- Port: `127.0.0.1:9927` on the host, for checks and `manage.py`
- Auth: Django's own login; accounts are made in `/admin/`. No Authentik (below)
- Data: one volume, `sillage_data` (`db.sqlite3` and `media/`), in the nightly
  volume backup with the container stopped

## Setup

1. `.env` from `.env.example`, `chmod 600 .env`. `SILLAGE_TAG` is a full commit
   sha that CI pushed to GHCR.
2. While the GHCR package is private, `homelab` needs a pull login once:
   `docker login ghcr.io -u <owner>` with a classic token scoped `read:packages`.
3. `docker compose up -d`. Migrations run at container start.
4. Admin account: `docker compose exec sillage python manage.py createsuperuser`.
   The other account is made in `/admin/`.

Upgrading is a new `SILLAGE_TAG` and `docker compose up -d`.

## Authentik: neither, on purpose

Sillage has its own login and is installed to the iPhone home screen. An
installed iOS PWA keeps its own cookie store and opens other hosts in an
in-app browser, so a forward-auth redirect to Authentik is a known way to
break the login loop. Not tested here; it was not worth testing for v1. Native OIDC is possible later
(`mozilla-django-oidc`) but is outside the spec's v1. The gate is the
`remote_ip` allowlist, as for every vhost here.

## What will bite you

- **`DJANGO_ALLOWED_HOSTS` is set in compose** from `PUBLIC_DOMAIN`. A request
  under any other name gets a 400, which is also how a missing `PUBLIC_DOMAIN`
  would show itself if compose did not refuse to render first.
- **Photos are never served directly.** They live in the volume and go
  through a view that checks access; there is no `/media/` route on Caddy.

## Measured (2026-12-14, first deploy)

- Healthy within seconds of start; migrations ran at boot. 53 containers after.
- From a workstation on the LAN: `/` redirects to `/login/`, the certificate
  verifies (the wildcard), the manifest is `application/manifest+json`, and a
  login POST through Caddy gets past CSRF (a wrong password re-renders, 200).
- `nosuch.<PUBLIC_DOMAIN>` resolved by hand to `homelab` still has its
  connection closed by `handle { abort }`.
- `status.py` clean; the backup container mounts `sillage_data`.

## Updating

Set `SILLAGE_TAG` in `.env` to the CI commit sha, then `docker compose pull`
and `up -d`; migrations run at boot. Before a release with a migration, copy
the database with SQLite's online backup (`docker exec sillage python -c`
using `sqlite3.backup` to `/data/db.pre-<name>.sqlite3`). Rollback: old tag in
`.env`, copy the backup over `/data/db.sqlite3` with the container stopped,
`up -d`.

2026-12-14, step 2 (catalog, tag `ecc7667`): healthy within 60 s,
`catalog.0001_initial` applied, Catalog page loads on the owner's Pixel.
2026-12-14, step 3 (shelf, tag `332528d`): healthy, `shelf.0001`/`0002_seed`
applied (5 statuses, 7 occasions); every page redirects to login; CSS is
served under a hashed name. My shelf loads logged in on the
owner's Pixel.

2026-12-14, step 4 (logging, tag `604c315`): healthy, `shelf.0003_logging`
applied; the Log picker loads logged in on the owner's Pixel. Photos go to
`/data/media` (created on first upload; `/data` is writable by the app user),
inside the backed-up volume and never served by Caddy. A production photo
upload is unproven.

2026-12-14, step 5 (sharing, tag `37fc14a`): healthy, `shelf.0004_sharing`
applied. Shares randall↔carter, both directions, added 2026-12-14.

2026-12-14, step 6 (tastings, tag `cacc377`): healthy, `tastings.0001` and
`shelf.0005` applied; Tastings page loads logged in on the owner's Pixel. The
first step 6 image failed to build: the build's system checks opened the
database before `/data` existed (fixed in the Dockerfile, `cacc377`).

2026-12-14, step 7 (blind tests, tag `314fea8`): healthy, no migration;
the blind-test form loads on the owner's Pixel.

2026-12-14, theme toggle (tag `39640b0`): healthy, no migration; the
light/dark button is on the login page and `sw.js` serves cache
`sillage-shell-v2`. Checked on the owner's Pixel against a local build before
the deploy, not against production.

2026-12-14, blind-reveal privacy fix (tag `4a7da7a`): healthy, no migration.
The shelf comparison on a blind reveal now shows only to viewers who may see
that shelf (covered by tests; not exercised in production, where both shelves
are shared both ways).

Pre-release copies kept on the volume and beside `.env`:
`db.pre-step7.sqlite3`, `.env.bak-step7`, `.env.bak-theme`, `.env.bak-privacy` (steps 2–6's
deleted 2026-12-14).
Delete once the next step is verified.

## Test restore (2026-12-14, step 8)

From archive `homelab-2026-12-14T11-44-15.tar.gz`, a manual
`scripts/run_backups.sh` run (3 min; 22 containers stopped and restarted;
both offsite jobs completed). Restored into a scratch volume, never into
`sillage_data`; the volume and the throwaway container were removed after.

- The archive holds `backup/sillage/db.sqlite3` (and `db.pre-step7.sqlite3`);
  no `-wal`/`-shm` sidecars. No `media/` yet: no photo has been uploaded.
- `PRAGMA integrity_check`: `ok`.
- Row counts match production read just before the run: 2 users, 5 statuses,
  7 occasions, 2 shares, every other table 0. Little data, so this proves the
  path, not volume.
- The same image (`314fea8`) on the restored volume, `--network none`, dummy
  secret: `migrate --check` has nothing to apply, `manage.py check` is clean,
  and Gunicorn serves the manifest (200) and `/` → `/login/` (200).

Unproven: that the B2 copy holds this archive (off-site jobs ran, but nothing
was restored from B2), and a photo round trip.

## Unverified

- Reaching it from off-LAN over the tailnet, and the PWA install on the son's
  phone (the owner's Pixel installed it 2026-12-14).
- A restore from the B2 off-site copy, and a photo surviving a restore (the
  local test restore passed 2026-12-14, see above).
- LAN clients that resolve through Pi-hole: no Local DNS Record yet, so Pi-hole
  drops the public answer as rebinding.
