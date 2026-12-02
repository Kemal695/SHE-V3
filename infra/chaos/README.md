# Staging chaos — how "nightly" actually runs

`pumba-staging.yaml` claims a nightly schedule, but nothing in CI can run it:
the GitHub-hosted runner cannot reach the staging Docker socket, and the
backend is not a container at all. The schedule lives on the STAGING HOST as
two systemd timers. Install once, then the "nightly chaos run" line in
`docs/RELEASE-CHECKLIST.md` refers to something real.

## 1. The pumba timer (container chaos)

`/etc/systemd/system/pumba.service`:

```ini
[Unit]
Description=SHE staging chaos — pumba (containers)
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
# pumba reads its own schedule (cron syntax) from the config and exits when
# the window ends; the timer just guarantees it is loaded every night.
ExecStart=/usr/bin/docker run --rm \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v /opt/she/infra/chaos/pumba-staging.yaml:/config.yml:ro \
  gaiaadm/pumba:pumba-0.10.0 \
  --log-level info --interval 6h kill --restarting \
  --schedule /config.yml
```

> NOTE: check `gaiaadm/pumba` tag pinning against your image policy before
> first run; the digest-pinned variant is preferred if you mirror images.

`/etc/systemd/system/pumba.timer`:

```ini
[Unit]
Description=Load the pumba chaos schedule nightly

[Timer]
OnCalendar=*-*-* 01:45:00
Persistent=true

[Install]
WantedBy=timers.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now pumba.timer
systemctl list-timers pumba.timer   # verify the next run
```

## 2. The backend-kill timer (host service chaos)

The backend runs as `she-backend.service` on app-1 (and app-2 if present) —
pumba cannot touch it. The "kill backend-1 → nginx routes to backend-2"
check from the release checklist is this unit, on ONE host at a time:

`/etc/systemd/system/she-chaos-backend.service`:

```ini
[Unit]
Description=SHE staging chaos — restart she-backend (drills failover)

[Service]
Type=oneshot
# Stop, give nginx its 10s upstream-health window, start again
ExecStart=/bin/sh -c 'systemctl stop she-backend; sleep 45; systemctl start she-backend'
```

`/etc/systemd/system/she-chaos-backend.timer`:

```ini
[Unit]
Description=Nightly backend failover drill

[Timer]
OnCalendar=*-*-* 02:30:00
Persistent=true

[Install]
WantedBy=timers.target
```

Install the pair on app-1 ONLY (never both hosts — the drill is the failover,
not an outage).

## 3. What to watch the morning after

- `journalctl -u she-backend --since "02:00" | grep -c ENT-SHADOW` — shadow
  counters survived the restart? They reset by design; note it in the
  graduation log (`docs/v3-specs/V3-STAGING-ACCEPTANCE.md` §3).
- `docker ps` — every killed container came back (restart policy).
- `curl -sf https://staging.she.et/actuator/health` — UP.
- EMQX dashboard — all three nodes running, devices reconnected.

Any SEV-1 alert during the window = the checklist item fails; investigate
before the next release gate.
