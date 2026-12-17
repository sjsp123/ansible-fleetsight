#!/bin/bash
# Wrapper for playbooks/standardise_dns.yml — declarative fleet resolver
# configuration (idm1 primary on lab-side connections, 1.1.1.1 fallback
# elsewhere; Fusion NAT DNS removed). Idempotent — a second run changes
# nothing. IdM/DNS server itself is excluded by the playbook.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f "$HOME/.vault_pass" ]; then
  export ANSIBLE_VAULT_PASSWORD_FILE="$HOME/.vault_pass"
fi

read -rp "Dry-run first (check mode)? [Y/n]: " dry
dry=${dry:-Y}

if [[ "$dry" =~ ^[Nn] ]]; then
  ansible-playbook playbooks/standardise_dns.yml --limit 'servers:!idm'
else
  ansible-playbook playbooks/standardise_dns.yml --limit 'servers:!idm' --check
fi
