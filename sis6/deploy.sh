#!/usr/bin/env bash
# SIS6: one command that builds the whole project from scratch.
#   1. OpenTofu: network, profile, backup volume, app VM (LXD)
#   2. Ansible:  everything inside the VM + edge proxy on the host
#   3. Smoke tests (part of the playbook, tag "test")
# Run on the Oracle host from the repository: ./sis6/deploy.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export PATH="$HOME/.venvs/ansible/bin:$PATH"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
start=$(date +%s)

step "Checking tools"
for t in tofu lxc ansible-playbook caddy; do
  command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }
done
tofu version | sed -n 1p; ansible --version | sed -n 1p; lxc version | sed -n 1p

step "OpenTofu: infrastructure"
tofu -chdir=tofu init -input=false >/dev/null
tofu -chdir=tofu apply -input=false -auto-approve

step "Ansible: collections"
ansible-galaxy collection install -r ansible/requirements.yml >/dev/null

step "Ansible: configuration and smoke tests"
cd ansible
ansible-playbook site.yml "$@"
cd ..

step "Done in $(( $(date +%s) - start ))s"
tofu -chdir=tofu output
echo "Demo login: demo, password in $(pwd)/ansible/credentials/demo_password"
