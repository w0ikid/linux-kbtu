#!/usr/bin/env bash
# Final project: re-run only the smoke tests against the running project.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/ansible"
export PATH="$HOME/.venvs/ansible/bin:$PATH"
set -a; . "$HOME/.config/linux-kbtu/telegram.env"; . "$HOME/.config/linux-kbtu/duckdns.env"; set +a
ansible-playbook site.yml --tags test "$@"
