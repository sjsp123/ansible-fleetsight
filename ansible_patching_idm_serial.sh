#!/bin/bash
# Wrapper for playbooks/patching_idm_serial.yml — serial IdM patching with
# post-reboot ipactl service verification (8 services must be RUNNING).
# Single IdM server = brief lab-wide auth/DNS window while it patches.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f "$HOME/.vault_pass" ]; then
  export ANSIBLE_VAULT_PASSWORD_FILE="$HOME/.vault_pass"
fi

read -rp "Target IdM host [idm1.lab.example.com]: " target_host
target_host=${target_host:-idm1.lab.example.com}

ansible-playbook playbooks/patching_idm_serial.yml \
  -e target_host="$target_host"
