# UPS on `pve`

`pve` runs from a USB UPS. NUT on `pve` watches it, pushes every power event
to the phone, and shuts the host down cleanly if a cut lasts. Installed by
`ansible/pve-host.yml` when the inventory sets `pve_ups`; the event script is
`scripts/ups-event.sh`.

## What happens in a cut

| Time on battery | What happens |
|---|---|
| 0 | `ONBATT`: push "UPS on battery"; a 10 min timer starts |
| mains back before 10 min | `ONLINE`: push, timer cancelled, nothing else |
| 10 min | `upsmon -c fsd`: the guests stop, then the host halts |
| host halted | NUT's `nutshutdown` hook tells the UPS to cut its outlets after 60 s (`offdelay`) |
| mains back | the UPS turns its outlets on (after at least `ondelay`, 120 s); the BIOS powers `pve` on; guests start by `onboot` order |

- **A timer, not low battery.** At this load the battery lasts far longer
  than 10 min (a GX1500U at 4% load reported `battery.runtime` 7025 s,
  about 117 min, when new), so the shutdown happens with plenty in hand. The UPS's own
  low-battery signal is still a backstop: `LOWBATT` shuts down at once.
- **The UPS must cut its outlets.** A host that halts while the UPS stays on
  stays off when mains returns, because the BIOS only powers on after a
  power *loss*. That is what `POWERDOWNFLAG` and `nutshutdown` are for.
- **Power race.** If mains returns during the shutdown, some UPSes ignore
  the kill command and the host would stay halted. `POWEROFF_WAIT=5m` in
  `nut.conf` reboots it instead after waiting 5 minutes.
- **CyberPower rounds delays down to whole minutes** (`usbhid-ups(8)`), so
  `offdelay` must be at least 60 and `ondelay` at least 120.
- **Anything between the UPS and the host must come back on by itself.** A
  smart plug in that path needs its power-on state set to *on*.

## Alerts reach the phone only if the network is up

Pushes go to ntfy on `homelab` through `notify.py`, which retries for 180 s.
If the router is not on the UPS, the network is down for the whole cut:
`ONBATT` and the shutdown are logged on `pve` (`journalctl -t homelab-ups`)
and may never reach the phone. The `ONLINE` push gets through once power
returns.

## First install: the USB device needs udev to run again

A UPS plugged in before NUT was installed keeps `root:root` on its USB
node, because NUT's udev rule (`62-nut-usbups.rules`) did not exist when it
was enumerated. The driver then fails with `Could not open any HID devices:
insufficient permissions on everything`. The playbook's restart handler runs
`udevadm trigger --subsystem-match=usb --action=change` first, which hands
the node to group `nut`.

## Checking it

```bash
upsc ups@localhost            # status, battery.charge, battery.runtime, ups.load
journalctl -t homelab-ups     # every event and whether the push went out
UPS_EVENT_DRY_RUN=1 /usr/local/lib/homelab/scripts/ups-event.sh onbatt
```

`COMMBAD`/`NOCOMM` (USB cable out, driver dead) are pushed too: while they
last, a cut is not detected and the host is not shut down.

## Not done here

- **Battery replacement**: lead-acid lasts about 3–5 years. NUT pushes
  `REPLBATT` if the UPS fails its self-test; a dated reminder is better.
- **Other hosts on the same UPS** (NUT secondaries): nothing else here can
  shut itself down safely enough to need it.
