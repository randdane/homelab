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
