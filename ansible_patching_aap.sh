#!/bin/bash
# Wrapper for playbooks/patching_aap.yml — controller-host patching with
# pre/post platform health checks (24 containers, gateway, disk).
# Reboots of the AAP controller host are a MANUAL EVENT by policy: the
# playbook reports needs-restarting but never reboots (a reboot would
# kill the platform mid-patch). Bounce aap27 yourself afterwards, then
# re-run this wrapper to re-verify platform health.
set -euo pipefail

cd "$(dirname "$0")/.."

# Vaulted group_vars decrypt automatically when the password file exists
if [ -f "$HOME/.vault_pass" ]; then
  export ANSIBLE_VAULT_PASSWORD_FILE="$HOME/.vault_pass"
fi

read -rp "Target AAP controller host [aap27.lab.example.com]: " target_host
target_host=${target_host:-aap27.lab.example.com}

read -rp "Override the no-auto-reboot policy if a reboot is required? (rare — [y/N]): " force_reboot
force_reboot=${force_reboot:-N}

extra_args=()
if [[ "$force_reboot" =~ ^[Yy] ]]; then
  extra_args+=(-e patching_aap_reboot_enabled=true)
fi

ansible-playbook playbooks/patching_aap.yml \
  -e target_host="$target_host" \
  "${extra_args[@]}"
