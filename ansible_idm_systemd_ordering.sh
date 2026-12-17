#!/bin/bash
# Wrapper for playbooks/idm_systemd_ordering.yml — deploy the stop-safe IdM
# systemd ordering drop-ins (Wants=dirsrv, NOT Requires=) on every IdM host.
# Backstory: Requires= made dirsrv stops propagate to krb5kdc/kadmin/pki.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f "$HOME/.vault_pass" ]; then
  export ANSIBLE_VAULT_PASSWORD_FILE="$HOME/.vault_pass"
fi

ansible-playbook playbooks/idm_systemd_ordering.yml
