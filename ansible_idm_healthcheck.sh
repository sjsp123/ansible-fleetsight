#!/bin/bash
# Runs ipa-healthcheck against the target IdM server(s) and reports the
# result - the same check behind the IdM Health tab in LinuxDB, but for an
# on-demand run (e.g. right after patching or rebooting an IdM host). Read-
# only.
#
# The playbook requires target_host as an explicit extra-var - its
# vars_prompt was removed 2026-10-19 so unattended runs (cron, AAP EE)
# can't hang waiting on stdin. This wrapper supplies it: it prompts for
# the target, defaulting to the [idm] inventory group (running
# ipa-healthcheck against non-IdM hosts isn't useful). Any extra
# arguments are passed through to the playbook unchanged (e.g.
# -e idm_hc_mode=replication_topology).

set -euo pipefail

TARGET="${1:-}"
if [ $# -gt 0 ]; then
    shift
fi

if [ -z "$TARGET" ]; then
    read -r -p "Target IdM host or group [idm]: " TARGET
fi
TARGET="${TARGET:-idm}"

ansible-playbook playbooks/idm_healthcheck.yml -e "target_host=$TARGET" "$@"
