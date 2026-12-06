# linux-kbtu

- `sis1/` filesystem layout for Vikunja
- `sis2/` roles, users, permissions, SSH, systemd unit (`run_all.sh <pubkey>`)
- `sis3/` package install, network map, ufw firewall, smoke test
- `sis4/` Ansible playbook that rebuilds everything from SIS1-3 on a plain Ubuntu 22.04 host, with smoke tests
- `sis5/` OpenTofu config that creates the LXD VMs (network, profile, volume, app and proxy VMs) and a Docker Hub image they run
- `sis6/` final project: one command (`sis6/deploy.sh`) builds the LXD VM with OpenTofu, configures Vikunja with the SIS4 roles plus backup and HTTPS edge roles, and runs smoke tests; `sis6/destroy.sh` removes it
