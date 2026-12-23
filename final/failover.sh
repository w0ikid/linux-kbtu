#!/usr/bin/env bash
# Manual failover to the Linode (Amsterdam), from the Oracle host:
#   ./final/failover.sh            promote the replica, move the domain, report to Telegram
#   ./final/failover.sh --force    even if the primary still answers (two primaries!)
#   ./final/failover.sh --check    only check that a failover would work
# If the Oracle host itself is gone, this machine cannot be used: in Linode Cloud
# Manager open SSH in the Cloud Firewall for your IP, then run on the Linode:
#   ssh ubuntu@<linode-ip> sudo kbtu-failover
# The log goes to logs/runs/failover-<time>.log.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
INV=../infra/linode/inventory.ini
IP=$(sed -n 's/^linode-ams ansible_host=\([^ ]*\).*/\1/p' "$INV")
KEY=$(sed -n 's/.*ansible_ssh_private_key_file=\([^ ]*\).*/\1/p' "$INV")
mkdir -p logs/runs
LOG="logs/runs/failover-$(date -u +%Y%m%dT%H%M%SZ).log"
[[ ${1:-} == --check ]] && LOG=/dev/null
ssh -i "$KEY" -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR \
  "ubuntu@$IP" sudo /usr/local/sbin/kbtu-failover "$@" 2>&1 \
  | while IFS= read -r line; do printf '%s %s\n' "$(date +%T)" "$line"; done | tee -a "$LOG"
exit "${PIPESTATUS[0]}"
