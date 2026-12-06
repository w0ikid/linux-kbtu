#!/usr/bin/env bash
# SIS6: re-run only the smoke tests against the running project.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/ansible"
export PATH="$HOME/.venvs/ansible/bin:$PATH"
ansible-playbook site.yml --tags test "$@"
