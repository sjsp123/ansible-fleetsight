# patching_history — shared patching-history CSV writer on the collector

A small `include_role` helper, not a standalone playbook: every patching
role (`roles/patching_idm`, `roles/patching_aap`, and anything else that
patches via `roles/system_update`-style runs) calls it after its
update/reboot work, so **all patching runs land in ONE CSV on the
collector** regardless of which role ran.

## What it does

1. Ensures the history directory exists on the collector
   (`delegate_to` the `[log_collector]` host, `throttle: 1`).
2. Writes the CSV header exactly once (stat-gated).
3. Appends one row per run per host.
4. Optionally saves full transaction detail (e.g. `dnf history info`
   output) as a timestamped per-host audit file under
   `<history-dir>/detail/<host>/`.

`throttle: 1` is load-bearing on the delegated writes: concurrent
`lineinfile` appends to one file race and lose rows.

## Caller contract

```yaml
- name: Record the patching run
  ansible.builtin.include_role:
    name: patching_history
  vars:
    patching_history_fields:
      - "{{ some_count }}"
      - "rebooted"
    patching_history_detail: "{{ dnf_history_info.stdout | default('') }}"
```

`patching_history_fields` supplies the values for the columns **after**
`Hostname,Date` — strings/ints, comma-free.

## Defaults (see `defaults/main.yml`)

| Variable | Default | Purpose |
|---|---|---|
| `patching_history_path` | `/linuxdb/patching/ansible_patching_history.csv` | Target CSV on the collector |
| `patching_history_header` | `Hostname,Date,Installed,Updated,Removed` | Written once at file creation |
| `patching_history_host` | `{{ inventory_hostname }}` | Row hostname (overridable for grouped runs) |
| `patching_history_fields` | `[]` | Row values after Hostname/Date |
| `patching_history_detail` | `""` | Optional full transaction audit text |
| `patching_history_file_ts` | timestamp | Filename stamp for the detail file |

Timestamps are pinned with `TZ=Europe/London` on the control node/EE to
match the repo-wide run-timestamp convention (lookups execute in UTC
otherwise).

## Consumers

- `roles/patching_idm` and `roles/patching_aap` — nightly cron patching
  (see README "Scheduled jobs").
- The counts CSV and per-host detail files are the patching evidence
  trail referenced by the main README's patching section.
