#!/bin/bash
# Wrapper for playbooks/register_fleet.yml — Satellite Global Registration
# for the whole fleet. Requires a FRESH registration token from Satellite
# (Hosts -> Register Host -> Generate) — tokens expire in ~4 hours and the
# playbook asserts on length, so never reuse an old one.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f "$HOME/.vault_pass" ]; then
  export ANSIBLE_VAULT_PASSWORD_FILE="$HOME/.vault_pass"
fi

read -rp "Satellite registration token (fresh, ~4h validity): " -rs reg_token
echo
[ -n "$reg_token" ] || { echo "ERROR: a registration token is required" >&2; exit 2; }

read -rp "Force re-registration even if already registered? [y/N]: " reg_force
reg_force=${reg_force:-N}

extra_args=(-e reg_token="$reg_token")
if [[ "$reg_force" =~ ^[Yy] ]]; then
  extra_args+=(-e reg_force=true)
fi

ansible-playbook playbooks/register_fleet.yml \
  "${extra_args[@]}"
