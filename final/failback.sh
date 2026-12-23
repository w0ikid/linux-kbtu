#!/usr/bin/env bash
# Back to the Oracle host after a failover, from the Oracle host:
#   1. stop Vikunja on the Linode (no more writes there)
#   2. copy its database (the newest data) into the primary on Oracle
#   3. remove the failover site on the Linode
#   4. deploy.sh: rebuilds the replica from the primary and points the domain back
# The log goes to logs/runs/failback-<time>.log (deploy.sh writes its own log too).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
INV=../infra/linode/inventory.ini
IP=$(sed -n 's/^linode-ams ansible_host=\([^ ]*\).*/\1/p' "$INV")
KEY=$(sed -n 's/.*ansible_ssh_private_key_file=\([^ ]*\).*/\1/p' "$INV")
linode() { ssh -i "$KEY" -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR "ubuntu@$IP" "$@"; }
app() { lxc exec sis6-app -- "$@"; }
mkdir -p logs/runs
LOG="logs/runs/failback-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(while IFS= read -r line; do printf '%s %s\n' "$(date +%T)" "$line"; done | tee -a "$LOG") 2>&1
t0=$(date +%s)

linode sudo test -e /var/lib/kbtu/failover-active || { echo "no failover is active, nothing to do"; exit 1; }
echo "failover active since $(linode sudo cat /var/lib/kbtu/failover-active)"

echo "==> primary container and database on Oracle"
[[ $(lxc list sis6-app -f csv -c s) == RUNNING ]] || lxc start sis6-app
for _ in $(seq 60); do app docker exec vikunja-db pg_isready -q -U vikunja 2>/dev/null && break; sleep 2; done
app docker exec vikunja-db pg_isready -U vikunja

echo "==> stop Vikunja on the Linode, copy its database"
linode sudo docker stop standby-vikunja >/dev/null
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
linode sudo docker exec standby-db pg_dump -U vikunja -d vikunja | gzip > "$tmp"
gzip -t "$tmp"
echo "dump: $(du -h "$tmp" | cut -f1)"

echo "==> load it into the primary"
app docker stop vikunja >/dev/null
app docker exec vikunja-db psql -q -v ON_ERROR_STOP=1 -U vikunja -d postgres \
  -c 'DROP DATABASE IF EXISTS vikunja WITH (FORCE)' -c 'CREATE DATABASE vikunja OWNER vikunja'
zcat "$tmp" | app docker exec -i vikunja-db psql -q -v ON_ERROR_STOP=1 -U vikunja -d vikunja >/dev/null
app docker start vikunja >/dev/null
echo "primary now holds $(app docker exec vikunja-db psql -tA -U vikunja -d vikunja -c 'select count(*) from projects') projects, $(app docker exec vikunja-db psql -tA -U vikunja -d vikunja -c 'select count(*) from tasks') tasks"

echo "==> remove the failover site on the Linode"
linode sudo rm -f /etc/caddy/failover/domain.caddy /var/lib/kbtu/failover-active
linode sudo systemctl reload caddy
echo "data moved back in $(( $(date +%s) - t0 )) s"

echo "==> deploy.sh: rebuild the replica, domain back to Oracle"
./deploy.sh
