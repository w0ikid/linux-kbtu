#!/usr/bin/env bash
# SIS6: removes everything the project created (edge block, VM, network,
# profile, volume, firewall rules, generated keys and secrets).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export PATH="$HOME/.venvs/ansible/bin:$PATH"

step() { printf '\n\033[1;31m==> %s\033[0m\n' "$*"; }

if [[ -f tofu/inventory.ini ]]; then
  step "Ansible: remove edge proxy block from the host Caddyfile"
  (cd ansible && ansible-playbook teardown.yml)
fi

step "OpenTofu: destroy infrastructure"
tofu -chdir=tofu init -input=false >/dev/null
tofu -chdir=tofu destroy -input=false -auto-approve

step "Remove generated secrets"
rm -rf ansible/credentials

step "Left on the host"
lxc list sis6 -f compact
echo "sis6 networks: $(lxc network list -f csv | grep -c '^sis6' || true)"
echo "sis6 volumes:  $(lxc storage volume list default -f csv | grep -c 'sis6' || true)"
echo "edge blocks in host Caddyfile: $(grep -c 'SIS6 vikunja' /etc/caddy/Caddyfile || true)"
