# linux-kbtu

Commands for the defense demo: [DEMO.md](DEMO.md).

- `sis1/` filesystem layout for Vikunja
- `sis2/` roles, users, permissions, SSH, systemd unit (`run_all.sh <pubkey>`)
- `sis3/` package install, network map, ufw firewall, smoke test
- `sis4/` Ansible playbook that rebuilds everything from SIS1-3 on a plain Ubuntu 22.04 host, with smoke tests
- `sis5/` OpenTofu config that creates the LXD containers (network, profile, volume, app and proxy) and a Docker Hub image they run
- `final/` final project: one command (`final/deploy.sh`) builds two servers with OpenTofu (the LXD container on the Oracle host and a Linode in Amsterdam from `infra/linode/`), configures Vikunja, a WireGuard tunnel, streaming replication to a hot standby with one-command failover, encrypted offsite backups and Prometheus alerts to Telegram with Ansible, and runs smoke tests; `final/destroy.sh` removes it
- `infra/linode/` OpenTofu config of the second server (Linode, Cloud Firewall, cloud-init)
