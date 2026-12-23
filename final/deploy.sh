#!/usr/bin/env bash
# Final project: one command that builds the whole project from scratch.
#   1. OpenTofu: network, profile, backup volume, app container (LXD)
#   2. Ansible:  everything inside the container + edge proxy on the host
#   3. Smoke tests (the playbook plays tagged "test")
# Every line is written with a timestamp to logs/runs/deploy-<time>.log,
# and every stage reports how long it took.
# Two servers: the Oracle host (this machine) and a Linode in Amsterdam
# (../infra/linode). Tokens come from ~/.config/linux-kbtu/*.env, never from git:
#   linode.env    LINODE_TOKEN=...
#   telegram.env  TELEGRAM_BOT_TOKEN=... TELEGRAM_CHAT_ID=...
#   duckdns.env   DUCKDNS_TOKEN=...   (public domain kbtu-linux.duckdns.org)
# Run on the Oracle host from the repository: ./final/deploy.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export PATH="$HOME/.venvs/ansible/bin:$PATH"
# Ansible prints the time of every task and the slowest tasks at the end.
export ANSIBLE_CALLBACKS_ENABLED=ansible.posix.profile_tasks,ansible.posix.timer
export PROFILE_TASKS_TASK_OUTPUT_LIMIT=15
ANSIBLE_ARGS=("$@")
for f in "$HOME"/.config/linux-kbtu/{linode,telegram,duckdns}.env; do
  [[ -r $f ]] || { echo "missing $f" >&2; exit 1; }
  # shellcheck source=/dev/null
  . "$f"
done
export LINODE_TOKEN TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID DUCKDNS_TOKEN
LINODE=../infra/linode

mkdir -p logs/runs
LOG="logs/runs/deploy-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(while IFS= read -r line; do printf '%s %s\n' "$(date +%T)" "$line"; done | tee -a "$LOG") 2>&1

STAGES=() TIMES=()
stage() {
  local name=$1 start
  shift
  printf '\n==> %s\n' "$name"
  start=$(date +%s)
  "$@"
  TIMES+=($(( $(date +%s) - start )))
  STAGES+=("$name")
  printf '<== %s: %ss\n' "$name" "${TIMES[-1]}"
}

preflight() {
  echo "host: $(hostname), $(uname -srm), $(date -u '+%F %T UTC')"
  for t in tofu lxc ansible-playbook caddy; do
    command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }
  done
  tofu version | sed -n 1p; ansible --version | sed -n 1p; lxc version | sed -n 1p
  echo "-- state before the run (empty = from scratch)"
  echo "sis6 instances: $(lxc list sis6 -f csv -c n | tr '\n' ' ')"
  echo "sis6 networks:  $(lxc network list -f csv | grep -c '^sis6' || true)"
  echo "cached images:  $(lxc image list -f csv | grep -c . || true)"
  echo "tofu resources: $(grep -c '"mode": "managed"' tofu/terraform.tfstate 2>/dev/null || true) (Oracle), $(grep -c '"mode": "managed"' $LINODE/terraform.tfstate 2>/dev/null || true) (Linode)"
  echo "tofu providers: $( [[ -d tofu/.terraform ]] && echo cached || echo none)"
  echo "collections:    $( [[ -d ansible/collections ]] && echo cached || echo none)"
}

tofu_init()  { tofu -chdir=tofu init -input=false -no-color && tofu -chdir=$LINODE init -input=false -no-color; }
linode_apply() { tofu -chdir=$LINODE apply -input=false -auto-approve -no-color; }
tofu_apply() { tofu -chdir=tofu apply -input=false -auto-approve -no-color; }
collections() { (cd ansible && ansible-galaxy collection install -r requirements.yml); }
configure()  { (cd ansible && ansible-playbook site.yml --skip-tags test "${ANSIBLE_ARGS[@]}"); }
smoke()      { (cd ansible && ansible-playbook site.yml --tags test "${ANSIBLE_ARGS[@]}"); }

T0=$(date +%s)
stage "Preflight"                          preflight
stage "OpenTofu init (providers)"          tofu_init
stage "OpenTofu apply: Linode (Amsterdam)" linode_apply
stage "OpenTofu apply: Oracle (LXD container)"    tofu_apply
stage "Ansible collections"                collections
stage "Ansible configuration (3 machines)"  configure
stage "Smoke tests"                        smoke
TOTAL=$(( $(date +%s) - T0 ))

printf '\n==> Summary\n'
for i in "${!STAGES[@]}"; do
  printf '  %-32s %5ss  %3s%%\n' "${STAGES[$i]}" "${TIMES[$i]}" "$(( TIMES[i] * 100 / (TOTAL > 0 ? TOTAL : 1) ))"
done
printf '  %-32s %5ss  (%dm%02ds)\n' "TOTAL" "$TOTAL" $((TOTAL / 60)) $((TOTAL % 60))
tofu -chdir=tofu output -no-color
tofu -chdir=$LINODE output -no-color
echo "Demo login: demo, password in $(pwd)/ansible/credentials/demo_password"
echo "Monitoring login: admin, password in $(readlink -f $LINODE)/credentials/monitor_password"
echo "Log: $(pwd)/$LOG"
