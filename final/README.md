# Final project — Vikunja on two servers, built from scratch with one command

Self-hosted task manager [Vikunja](https://vikunja.io) with PostgreSQL. The primary runs on
the Oracle Cloud host (Frankfurt) inside an isolated LXD container; a second server on Linode
(Amsterdam) keeps encrypted offsite backups, a warm standby of Vikunja and the monitoring
that sends alerts to Telegram. The project joins all previous SIS work:

| Layer | Tool | Comes from |
|---|---|---|
| LXD container, private network, profile, backup volume | OpenTofu, `lxd` provider (`tofu/`) | SIS5 |
| Linode server, Cloud Firewall, cloud-init admin user | OpenTofu, `linode` provider (`../infra/linode`) | final |
| OS packages, Docker, users, ACL, sudoers, SSH hardening, Vikunja stack, Caddy, ufw | Ansible roles (`../sis4/roles`) | SIS1–SIS4 |
| Public HTTPS entry on the Oracle host (Let's Encrypt) | role `edge` | final |
| WireGuard tunnel Oracle ↔ Linode | role `wireguard` | final |
| Nightly dump, local copy + encrypted offsite copy (restic) | roles `backup`, `offsite` | final |
| Warm standby rebuilt nightly from the offsite backup | role `standby` | final |
| Prometheus, blackbox, node_exporter, Alertmanager → Telegram; watchdog of the monitoring | roles `monitoring`, `watchdog` | final |
| Smoke tests for every role, both networks and both public URLs | `tasks/test.yml` of each role | SIS4 + final |

## Architecture

```
                        Internet
              ┌────────────┴─────────────────────────────┐
           443│                                           │443 (standby, monitoring UI)
              ▼                                           ▼
 Oracle host 130.61.33.223 (Frankfurt, arm64)     Linode (Amsterdam, x86_64, 4 vCPU / 8 GB)
 │ Caddy edge, Let's Encrypt                      │ Cloud Firewall: 22 + 51820/udp from Oracle only, 80/443 open
 │ OpenTofu + Ansible (control node), LXD         │ ufw: 22/80/443 + 51820/udp; 8000 on wg0 from 10.77.0.1
 │ wg0 10.77.0.1 ──────── WireGuard ────────────► │ wg0 10.77.0.2
 │ node_exporter (wg0 only), watchdog timer       │ restic REST server (append-only, wg0 only)
 │                                                │ standby Vikunja + PostgreSQL (rebuilt 04:00)
 └─ sis6br0 10.66.6.0/24 (NAT) ──TLS──┐           │ Prometheus + blackbox + Alertmanager ──► Telegram
                                      ▼           │ Caddy: vikunja-standby.<ip>.sslip.io, monitor.<ip>.sslip.io
    sis6-app 10.66.6.10 (LXD container, 2 CPU, 2 GiB)
      ufw: 22/80/443 only
      Caddy :443 ──> 127.0.0.1:3456 Vikunja ──> PostgreSQL 17 (no published port)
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

On the Oracle host, with the two tokens outside git:

```bash
mkdir -p ~/.config/linux-kbtu && chmod 700 ~/.config/linux-kbtu
echo 'export LINODE_TOKEN=...' > ~/.config/linux-kbtu/linode.env
printf 'export TELEGRAM_BOT_TOKEN=...\nexport TELEGRAM_CHAT_ID=...\n' > ~/.config/linux-kbtu/telegram.env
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

Cold run after `destroy.sh --all --purge` (`logs/runs/deploy-20261223T161422Z.log`):

| Stage | Time |
|---|---|
| OpenTofu init (download providers) | 9 s |
| OpenTofu apply: Linode (Amsterdam) | 120 s |
| OpenTofu apply: Oracle (LXD container, image download, cloud-init) | 143 s |
| Ansible configuration, 3 machines, 134 tasks | 285 s |
| Smoke tests, 97 tasks | 104 s |
| **Total** | **662 s (11 min 02 s)** |

The smoke tests (plays tagged `test`):

* every role checks its own result on each machine (services, users, sudo rules, sshd, ufw, ...);
* from the Oracle host: ports 22/80/443 of the container and of the Linode are open, every internal port is closed;
* the tunnel: fresh handshake, ping, the Linode reaches the app container through it, no private key in the config;
* backup: a dump is taken, valid gzip with the Vikunja schema, the encrypted copy reaches the Linode and `restic check` passes;
* standby: rebuilt from that backup, the numbers of users, projects and tasks equal the primary's, demo login works on the standby URL;
* monitoring: Prometheus and Alertmanager configs valid, every target up and every probe green, Telegram receiver present, UI needs a login;
* end to end through the public URL: valid certificate, web UI, login as `demo`, create / read / delete a project.

## Alerts (Telegram)

| Alert | When |
|---|---|
| VikunjaDown | primary site not answering 200 for 30 s |
| StandbyDown | standby site down for 2 min |
| OracleHostUnreachable | Oracle host does not answer on 22 for 1 min |
| TunnelDown, AppVMUnreachable | Linode cannot reach the Oracle host or the app container through the tunnel |
| CertificateExpiresSoon | under 14 days left |
| DiskAlmostFull | root disk over 85% on either server |
| OffsiteBackupStale, StandbyRestoreStale | no new offsite snapshot / no successful restore for 26 h |

Every alert also sends a message when it is resolved. The Oracle host checks the monitoring
itself every 2 minutes and reports to Telegram if it stops answering.

Demo: `lxc exec sis6-app -- docker stop vikunja`, a red message arrives in about a minute,
`docker start vikunja`, a "fixed" message follows.

Failover: the standby is a full copy as of the last night (or the last test run). If the
Oracle host is lost, users open the standby URL; with a real domain only the DNS record changes.

## Security

* Two firewalls per server: the cloud one (OCI rules, Linode Cloud Firewall) and ufw with default deny.
  Public: 22/80/443 only. The Linode takes SSH and WireGuard from the Oracle IP alone.
* Vikunja (3456), PostgreSQL (5432), Caddy admin (2019), restic (8000), Prometheus (9090),
  Alertmanager (9093) and the exporters are bound to loopback, the Docker network or wg0 only; tests check this from outside.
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
