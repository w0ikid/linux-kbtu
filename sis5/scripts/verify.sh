#!/usr/bin/env bash
# Checks the environment built by sis5/tofu. Run on the Oracle host.
set -uo pipefail
cd "$(dirname "$0")/../tofu"
KEY=./sis5_ed25519
URL=$(tofu output -raw url)
fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "OK   $1"; else echo "FAIL $1"; fail=1; fi; }

echo "== LXD objects"
lxc list sis5 -c ns4tS -f compact
lxc network show sis5br0 | sed -n '1,8p'
lxc profile show sis5-base | sed -n '1,20p'
lxc storage volume list default -f compact | grep -E 'NAME|sis5'
echo
echo "== Limits and devices per VM"
for vm in $(lxc list sis5 -c n -f csv); do
  printf '%-11s cpu=%s mem=%s root=%s ip=%s\n' "$vm" \
    "$(lxc config get "$vm" limits.cpu)" "$(lxc config get "$vm" limits.memory)" \
    "$(lxc config device get "$vm" root size)" "$(lxc config device get "$vm" eth0 ipv4.address)"
done
echo
echo "== Checks"
for ip in 10.55.5.11 10.55.5.12 10.55.5.10; do
  check "ssh ubuntu@$ip with key from tofu" "ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes ubuntu@$ip true"
done
for vm in sis5-app-1 sis5-app-2; do
  check "$vm: docker container sis5-hello running" "lxc exec $vm -- sh -c 'docker ps --format {{.Image}} | grep -q w0ikid/sis5-hello'"
done
check "proxy: nginx active" "lxc exec sis5-proxy -- systemctl is-active nginx"
check "proxy logs on custom volume" "lxc exec sis5-proxy -- findmnt /var/log/nginx"
check "load balancer answers on $URL" "curl -sf $URL"
echo
echo "== Image inside app VM"
lxc exec sis5-app-1 -- docker image ls w0ikid/sis5-hello
echo
echo "== 4 requests through the proxy (round-robin)"
for i in 1 2 3 4; do curl -s "$URL"; done
exit $fail
