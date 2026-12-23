# Final project — Vikunja on two servers, built from scratch with one command

Self-hosted task manager [Vikunja](https://vikunja.io) with PostgreSQL. The primary runs on
the Oracle Cloud host (Frankfurt) inside an isolated LXD container; a second server on Linode
(Amsterdam) holds a hot standby (a streaming replica of the database, seconds behind),
the encrypted offsite backups and the monitoring that sends alerts to Telegram. One command
moves the site to Amsterdam if Oracle is lost (`failover.sh`), one brings it back (`failback.sh`).
Users open **https://kbtu-linux.duckdns.org**. The project joins all previous SIS work:

| Layer | Tool | Comes from |
|---|---|---|
| LXD container, private network, profile, backup volume | OpenTofu, `lxd` provider (`tofu/`) | SIS5 |
| Linode server, Cloud Firewall, cloud-init admin user | OpenTofu, `linode` provider (`../infra/linode`) | final |
| OS packages, Docker, users, ACL, sudoers, SSH hardening, Vikunja stack, Caddy, ufw | Ansible roles (`../sis4/roles`) | SIS1–SIS4 |
| Public HTTPS entry on the Oracle host (Let's Encrypt) | role `edge` | final |
| WireGuard tunnel Oracle ↔ Linode | role `wireguard` | final |
| Nightly dump, local copy + encrypted offsite copy (restic) | roles `backup`, `offsite` | final |
| Streaming replication of PostgreSQL to the Linode (primary side) | role `replication` | final |
| Hot standby, failover script, nightly restore check of the backups | role `standby` | final |
| Prometheus, blackbox, node_exporter, Alertmanager → Telegram; watchdog of the monitoring | roles `monitoring`, `watchdog` | final |
| Smoke tests for every role, both networks and both public URLs | `tasks/test.yml` of each role | SIS4 + final |

## Architecture

```
                        Internet
              ┌────────────┴─────────────────────────────┐
           443│ kbtu-linux.duckdns.org                    │443 (domain after a failover, monitoring UI)
              ▼                                           ▼
 Oracle host 130.61.33.223 (Frankfurt, arm64)     Linode (Amsterdam, x86_64, 4 vCPU / 8 GB)
 │ Caddy edge, Let's Encrypt                      │ Cloud Firewall: 22 + 51820/udp from Oracle only, 80/443 open
 │ OpenTofu + Ansible (control node), LXD         │ ufw: 22/80/443 + 51820/udp; 8000 on wg0 from 10.77.0.1
 │ wg0 10.77.0.1 ──────── WireGuard ────────────► │ wg0 10.77.0.2
 │ node_exporter (wg0 only), watchdog timer       │ restic REST server (append-only, wg0 only)
 │                                                │ PostgreSQL hot standby (streaming replica)
 │                                                │ Vikunja: starts here only on failover
 └─ sis6br0 10.66.6.0/24 (NAT) ──TLS──┐           │ Prometheus + blackbox + Alertmanager ──► Telegram
                                      ▼           │ Caddy: vikunja-standby.<ip>.sslip.io, monitor.<ip>.sslip.io
    sis6-app 10.66.6.10 (LXD container, 2 CPU, 2 GiB)
      ufw: 22/80/443 only
      Caddy :443 ──> 127.0.0.1:3456 Vikunja ──> PostgreSQL 17
                                                 └─ 10.66.6.10:5432, only for 10.77.0.2:
                                                    WAL stream through the tunnel ──> Linode replica
      vikunja-backup.timer 03:00 ──> /var/backups/vikunja (LXD volume)
                                 └─> restic through the tunnel ──> Linode
```

`sis6-app` is an LXD system container, not a full VM: the Oracle Ampere host has no
nested virtualization (no `/dev/kvm`). It has its own systemd, network, users, ufw and
resource limits, and runs Docker inside (`security.nesting`). So the project has two
VPS in two clouds (Oracle, Linode) and one LXD container on the Oracle host.

The Oracle side opens the tunnel, so no inbound UDP rule is needed in the OCI security list.
The Linode also reaches the app container network (10.66.6.0/24) through the tunnel; the Oracle host routes it.

## One button

On the Oracle host, with the tokens outside git:

```bash
mkdir -p ~/.config/linux-kbtu && chmod 700 ~/.config/linux-kbtu
echo 'export LINODE_TOKEN=...' > ~/.config/linux-kbtu/linode.env
printf 'export TELEGRAM_BOT_TOKEN=...\nexport TELEGRAM_CHAT_ID=...\n' > ~/.config/linux-kbtu/telegram.env
echo 'export DUCKDNS_TOKEN=...' > ~/.config/linux-kbtu/duckdns.env
chmod 600 ~/.config/linux-kbtu/*.env

git clone https://github.com/w0ikid/linux-kbtu.git && cd linux-kbtu
./final/deploy.sh                 # both servers + configuration + smoke tests
./final/smoke_test.sh             # smoke tests only
./final/destroy.sh                # remove the Oracle side; the Linode keeps backups and monitoring
./final/destroy.sh --all --purge  # remove everything, also caches, for a cold run
```

`deploy.sh` prints the state of the host before the run, runs `tofu apply` for the Linode and
for the LXD container, then `ansible-playbook site.yml`, and ends with a table of stage times. Every
line goes to `logs/runs/deploy-<time>.log` with a timestamp; Ansible adds per-task times.

Cold run after `destroy.sh --all --purge` (`logs/runs/deploy-20261223T202213Z.log`):

| Stage | Time |
|---|---|
| OpenTofu init (download providers) | 9 s |
| OpenTofu apply: Linode (Amsterdam) | 132 s |
| OpenTofu apply: Oracle (LXD container, image download, cloud-init) | 138 s |
| Ansible configuration, 3 machines, 18 roles, 154 tasks | 318 s |
| Smoke tests, 107 tasks | 103 s |
| **Total** | **702 s (11 min 42 s)** |

A repeat run on the running project takes about 3.5 min and changes nothing (`changed=0`).
Failover drill: `logs/runs/failover-20261223T203449Z.log` (13 s), back with `failback-20261223T203520Z.log`.

The smoke tests (plays tagged `test`):

* every role checks its own result on each machine (services, users, sudo rules, sshd, ufw, ...);
* from the Oracle host: ports 22/80/443 of the container and of the Linode are open, every internal port is closed;
* the tunnel: fresh handshake, ping, the Linode reaches the app container through it, no private key in the config;
* backup: a dump is taken, valid gzip with the Vikunja schema, the encrypted copy reaches the Linode and `restic check` passes;
* replication: the Linode streams from the primary through its slot; a project written through the public API appears in the replica (measured, about 0.1 s); the failover check passes;
* restore check: that backup restored into a throwaway database holds the same users, projects and tasks as the primary;
* monitoring: Prometheus and Alertmanager configs valid, every target up and every probe green, Telegram receiver present, UI needs a login;
* end to end through the public URL: valid certificate, web UI, login as `demo`, create / read / delete a project.

## Alerts (Telegram)

| Alert | When |
|---|---|
| VikunjaDown | primary site not answering 200 for 30 s |
| DomainDown | the public domain (Oracle, or the Linode after a failover) down for 1 min |
| ReplicaNotStreaming, ReplicaMetricsMissing | the replica stopped receiving data for 3 min / no replica metrics |
| FailoverActive | the site runs on the Linode |
| OracleHostUnreachable | Oracle host does not answer on 22 for 1 min |
| TunnelDown, AppVMUnreachable | Linode cannot reach the Oracle host or the app container through the tunnel |
| CertificateExpiresSoon | under 14 days left |
| DiskAlmostFull | root disk over 85% on either server |
| OffsiteBackupStale, StandbyRestoreStale | no new offsite snapshot / no successful restore check for 26 h |

Every alert also sends a message when it is resolved. The Oracle host checks the monitoring
itself every 2 minutes and reports to Telegram if it stops answering.

Demo: `lxc exec sis6-app -- docker stop vikunja`, a red message arrives in about a minute,
`docker start vikunja`, a "fixed" message follows.

## Failover

The Linode PostgreSQL is a hot standby: it replays the primary's WAL as it comes, so it
is seconds behind (RPO of seconds). Vikunja does not run there until a failover, because
it needs a writable database.

```bash
./final/failover.sh --check   # would it work? (replica streaming, token, domain)
./final/failover.sh           # Oracle lost: move the site to Amsterdam
./final/failback.sh           # Oracle is back: copy the data back, rebuild the replica
```

`failover.sh` runs `kbtu-failover` on the Linode:

1. refuses while the primary still answers, because two primaries would split the data (`--force` to override);
2. promotes the replica (`pg_promote`), so it accepts writes;
3. starts Vikunja on it;
4. points `kbtu-linux.duckdns.org` to the Linode (DuckDNS API, TTL 60 s) and serves it with a Let's Encrypt certificate;
5. reports to Telegram.

In the drill (`logs/runs/failover-*.log`) this takes about 15 s plus the certificate.
The decision is a person's, made on the Telegram alert: an automatic switch without a third
node to break ties could promote the Linode while Oracle is only cut off from it, and two
primaries would split the data. If the Oracle host is gone completely, open SSH for your
own IP in the Linode Cloud Firewall (Cloud Manager) and run `sudo kbtu-failover` on the Linode.

`failback.sh` stops Vikunja on the Linode, copies its database into the primary, removes the
failover site and runs `deploy.sh`, which sees that the Linode database is no longer a replica,
copies the primary again (`pg_basebackup`) and points the domain back to Oracle.

Not covered: attachments (`/var/lib/vikunja/files`) are not replicated, only the database.

## Security

* Two firewalls per server: the cloud one (OCI rules, Linode Cloud Firewall) and ufw with default deny.
  Public: 22/80/443 only. The Linode takes SSH and WireGuard from the Oracle IP alone.
* Vikunja (3456), Caddy admin (2019), restic (8000), Prometheus (9090),
  Alertmanager (9093) and the exporters are bound to loopback, the Docker network or wg0 only; tests check this from outside.
* PostgreSQL is published on the container address for the replica only. Docker ports skip ufw,
  so a `DOCKER-USER` rule drops every source but 10.77.0.2 (the Linode through WireGuard);
  `pg_hba` admits only the `replicator` role from that address; the WAL travels inside the tunnel.
* TLS everywhere: Let's Encrypt on both public sites, the edge → container hop verifies the container's internal CA, WireGuard between clouds.
* sshd: no root login, no passwords, `AllowGroups` list. SSH keys are generated by OpenTofu per deployment.
  WireGuard keys are generated on each host and never leave it (the config loads the key from a file).
* Role groups and users (sysadmin, deploy, audit, automation, backup) with least-privilege sudoers
  validated by `visudo`; ACLs on application directories. The backup job runs as `backup_op`.
* Vikunja runs as the unprivileged `vikunja` account; registration is disabled.
* Offsite backups are encrypted by restic before they leave the container. The REST server is append-only:
  the primary can add snapshots but cannot delete them.
* Secrets are generated on the control node on the first run and are git-ignored:
  `ansible/credentials/` (removed by `destroy.sh`) and `../infra/linode/credentials/`
  (restic key and the standby secrets, kept until `destroy.sh --all`, because the offsite backups need them).
  API tokens live in `~/.config/linux-kbtu/` with mode 600.
