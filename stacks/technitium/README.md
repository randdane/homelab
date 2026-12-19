# Technitium DNS

**What:** Recursive/authoritative DNS server with blocklists, per-client
policy and a web UI.
**Why I care:** Replacing Pi-hole (Vikunja #87, "Research Technitium DNS
Server as a Pi-hole replacement"). The October research below found parity;
since 2026-12-15 it runs on `homelab` beside Pi-hole to prove itself before
the Pi is retired. `lifecycle: developing` until then.
**URL:** `https://technitium.${PUBLIC_DOMAIN}` (Authentik forward-auth, then
Technitium's own `admin` login, password from `.env`).
DNS on `${HOMELAB_HOST}:53`: `dig @<homelab LAN address> example.com`.

## The trial

1. **Nothing points at it at first.** Test it with `dig` and from one
   workstation.
2. **Then it replaces `8.8.8.8`** as the second DHCP DNS server on `dream`'s
   Default network. That removes the unfiltered fallback and puts real
   clients on it, with Pi-hole still first.
3. **Then it goes first**, Pi-hole second, then the Pi is retired. The
   `agents` VLAN (pinned to Pi-hole's address in `200.fw` and on `dream`)
   and the `iot` VLAN (which reaches Pi-hole on its own leg, not through
   `dream`) each need their own step.

## What will bite you

- **Port 53 binds to `HOMELAB_HOST` only.** `systemd-resolved` holds
  `127.0.0.53` and `127.0.0.54` on :53; a wildcard bind would collide.
- **`101.fw` must allow udp/tcp 53 from the LAN**, or every query times out
  at `pve`'s firewall. Prove it on VM 199 first (`deploy-checklist`).
- **It fails open.** With too little memory the block lists never load and it
  keeps resolving with nothing blocked (Findings, below). The container
  health check only resolves a name; a Kuma DNS monitor that expects a
  blocked name to answer `0.0.0.0` or NXDOMAIN is what notices.
- **Image pinned:** it migrates its config in `/etc/dns` on upgrade.
- **`DNS_SERVER_ADMIN_PASSWORD` only applies on first start.**

## Findings (2026-10-06, 15.6.0, laptop instance)

Pi-hole parity holds: every Pi-hole feature in use has a tested equivalent.

- **Apps exist under these names:** Advanced Blocking (block lists, regex,
  groups by client IP or subnet), DNS Rebinding Protection, Query Logs
  (Sqlite), and Log Exporter (file, HTTP or syslog).
- **Local records:** a primary zone named after the vhost itself
  (`vikunja.<PUBLIC_DOMAIN>`, A record at the apex) answers locally without
  shadowing the parent: sibling vhosts, the apex and MX still resolve
  publicly, unknown names still return NXDOMAIN, and names under the
  vhost's zone return NXDOMAIN. Never create a zone for `<PUBLIC_DOMAIN>`
  itself.
- **Rebinding:** with no app installed, a public name with a private answer
  passes straight through. That fixes the problem Pi-hole's local records exist
  to work around. With DNS Rebinding Protection on, the result is `NOERROR`
  with zero answers, same as Pi-hole, but locally hosted zones are exempt, so a
  vhost zone with a private address still answers.
- **Clustering:** join works and zones reach the secondary, but heartbeat and
  config sync (Allowed, Blocked, Apps, Settings) then fail with
  `UntrustedRoot` against the primary's self-signed web certificate.
  `ignoreCertificateErrors` covers the join call only. So a domain blocked on
  the primary is not blocked on the secondary. A two-node deployment needs
  each node's web service (port 53443) on a certificate the others trust.
  Not tested with a trusted certificate; the owner decided that is not needed
  for the decision.
- **Memory with Pi-hole's 48 block lists** (1,597,862 domains), measured on
  x86_64 from a cold restart under a cgroup cap, not on ARM:

  | Cap | Peak | Settled | Blocking |
  |---|---|---|---|
  | none | 760 MiB | 450 MiB | works |
  | 600 MiB | 481 MiB | 452 MiB | blocks within 5 s |
  | 400 MiB | 306 MiB | 176 MiB | **never loads** |

  At 400 MiB the load throws `System.OutOfMemoryException` in
  `BlockListZoneManager.LoadBlockLists`, and the server **fails open**: it
  keeps resolving with no container restart, no OOM kill and nothing blocked.
  A health check that only resolves a name stays green through that, so a
  real deployment needs a probe that expects a blocked name to return
  NXDOMAIN. The `pihole` Pi 3 has 1 GB, so the budget is tight but workable
  if Technitium runs alone on it.

## Deployed on `homelab` (2026-12-15, 15.6.2)

- Built-in blocking (Settings → Blocking), not the Advanced Blocking app:
  the same 13 list URLs as Pi-hole, `AnyAddress` (answers `0.0.0.0`),
  updated every 24 h. 1,113,670 blocked domains against Pi-hole's 1,113,671;
  `doubleclick.net`, `ad.doubleclick.net` and `googleadservices.com` answer
  `0.0.0.0` on both. 257 MiB RAM with the lists loaded.
- Uptime Kuma: "Technitium" (web UI over `edge`) and "Technitium blocking"
  (DNS monitor, `doubleclick.net` must answer `0.0.0.0`), both on ntfy.
- Trial step 2 since 2026-12-15: the router's Default network hands out
  Pi-hole first and Technitium second. Its fourth slot held `1.1.1.1`, a
  way around both filters, until it was cleared on 2026-12-19 (read back
  through the UniFi API; the phone and the laptop renewed and listed only the
  two). IoT
  hands out Pi-hole's iot leg then Technitium, with no public resolver, since
  2026-12-19: `101.fw` admits port 53 from iot, and a fresh lease on an iot VM
  listed only the two. Guest keeps a public resolver on purpose, so visitors
  are never left without DNS, and reaches only Pi-hole's iot leg.
- Query Logs (Sqlite) 9.1.3 since 2026-12-19, installed from Apps → App
  Store, then config changed to `maxLogDays` 30, `maxLogRecords` 2000000
  and `enableVacuum` true. The default of 10,000 records fills in hours.
  The database is `querylogs.db` in the `data` volume, so it is backed up.
  Clients on the tailnet are logged by their tailnet address, not their LAN
  address.
