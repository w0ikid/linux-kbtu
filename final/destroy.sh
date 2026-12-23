#!/usr/bin/env bash
# Final project: removes everything the project created (edge block, container, network,
# profile, volume, image, firewall rules, generated keys and secrets).
#   ./final/destroy.sh          remove the project
#   ./final/destroy.sh --purge  also remove downloaded OpenTofu providers and
#                              Ansible collections, so the next deploy starts cold
#   ./final/destroy.sh --all    also remove the Linode (offsite backups, standby,
#                              monitoring) and its long-lived secrets
# Without --all the Linode stays: it keeps the offsite backups and keeps
# watching, so it reports the primary as down.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export PATH="$HOME/.venvs/ansible/bin:$PATH"
PURGE=false ALL=false
for a in "$@"; do
  case $a in
    --purge) PURGE=true ;;
    --all) ALL=true ;;
    *) echo "unknown option $a" >&2; exit 1 ;;
  esac
done
LINODE=../infra/linode
. "$HOME/.config/linux-kbtu/linode.env"
export LINODE_TOKEN

mkdir -p logs/runs
LOG="logs/runs/destroy-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(while IFS= read -r line; do printf '%s %s\n' "$(date +%T)" "$line"; done | tee -a "$LOG") 2>&1

step() { printf '\n==> %s\n' "$*"; }
start=$(date +%s)

if [[ -f tofu/inventory.ini ]]; then
  step "Ansible: remove edge proxy block from the host Caddyfile"
  (cd ansible && ansible-playbook teardown.yml)
fi

step "OpenTofu: destroy infrastructure"
tofu -chdir=tofu init -input=false -no-color >/dev/null
tofu -chdir=tofu destroy -input=false -auto-approve -no-color

step "Remove generated secrets"
rm -rf ansible/credentials

if $ALL; then
  step "OpenTofu: destroy the Linode"
  tofu -chdir=$LINODE init -input=false -no-color >/dev/null
  tofu -chdir=$LINODE destroy -input=false -auto-approve -no-color
  rm -rf "$LINODE/credentials"
fi

if $PURGE; then
  step "Purge caches (OpenTofu providers, Ansible collections)"
  rm -rf tofu/.terraform $LINODE/.terraform ansible/collections
fi

step "Left on the host"
echo "sis6 instances: $(lxc list sis6 -f csv -c n | grep -c . || true)"
echo "sis6 networks:  $(lxc network list -f csv | grep -c '^sis6' || true)"
echo "sis6 volumes:   $(lxc storage volume list default -f csv | grep -c 'sis6' || true)"
echo "cached images:  $(lxc image list -f csv | grep -c . || true)"
echo "edge blocks in host Caddyfile: $(grep -c "vikunja edge" /etc/caddy/Caddyfile || true)"
echo "wireguard on host: $(systemctl is-active wg-quick@wg0 2>/dev/null || true)"
echo "linode resources: $(grep -c '"mode": "managed"' $LINODE/terraform.tfstate 2>/dev/null || true)"
echo "tofu providers: $( [[ -d tofu/.terraform ]] && echo cached || echo none)"
echo "collections:    $( [[ -d ansible/collections ]] && echo cached || echo none)"
echo "Done in $(( $(date +%s) - start ))s. Log: $(pwd)/$LOG"
