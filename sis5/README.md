# SIS5: VM provisioning with OpenTofu

Builds the SIS5 environment from scratch on the Oracle Cloud host
(VM.Standard.A1.Flex, arm64, Ubuntu 22.04). The host has no `/dev/kvm`, so the
"VMs" are LXD system containers: they boot their own systemd from the Ubuntu
22.04 cloud image, have their own network stack, SSH server and resource limits.

```
app/      Go HTTP service + multi-arch Dockerfile -> docker.io/w0ikid/sis5-hello:1.0
tofu/     OpenTofu config (provider terraform-lxd/lxd ~> 3.1)
scripts/  verify.sh - checks the running environment
logs/     output of apply, verify, destroy and the run from scratch
```

## What OpenTofu creates

| Object | Name | Details |
|---|---|---|
| OS image | `lxd_image.ubuntu` | `ubuntu:22.04` from cloud-images.ubuntu.com, arm64 |
| Network | `sis5br0` | bridge, 10.55.5.0/24, NAT, DHCP .100-.200, IPv6 off, DNS `sis5.lan` |
| Host firewall | `terraform_data.host_firewall` | iptables ACCEPT for the bridge (Docker FORWARD DROP, Oracle INPUT REJECT) |
| Profile | `sis5-base` | nesting for Docker, autostart, eth0 on `sis5br0`, root on pool `default` |
| Volume | `sis5-proxy-logs` | custom 1 GiB volume, mounted to `/var/log/nginx` of the proxy |
| VM | `sis5-app-1`, `sis5-app-2` | 1 CPU, 768 MiB, 6 GiB, 10.55.5.11/.12, Docker + `w0ikid/sis5-hello:1.0` |
| VM | `sis5-proxy` | 1 CPU, 512 MiB, 3 GiB, 10.55.5.10, nginx round-robin; host `127.0.0.1:8095` -> `:80` |
| SSH key | `tls_private_key.ssh` | ED25519, written to `tofu/sis5_ed25519` (git-ignored) |
| Inventory | `tofu/inventory.ini` | Ansible inventory for the new VMs (git-ignored) |

## Usage (on the Oracle host)

```bash
# 1. image
cd sis5/app
docker buildx build --platform linux/amd64,linux/arm64 \
  --build-arg VERSION=1.0 -t w0ikid/sis5-hello:1.0 --push .

# 2. VMs
cd ../tofu
tofu init
tofu apply
../scripts/verify.sh
curl http://127.0.0.1:8095/

# 3. from scratch
tofu destroy
tofu apply                     # or: tofu apply -var prefix=sis5b  (new names)
```
