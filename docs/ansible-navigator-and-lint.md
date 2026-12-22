# Learning ansible-navigator and ansible-lint (on admin1)

How to run playbooks inside execution environments (EEs) with
`ansible-navigator`, and how linting fits in — written from the actual
first-run experience on admin1, including the two gotchas that stop
most first runs.

State of the box (verified 2026-12-22):

| Tool | Where | Version |
|---|---|---|
| `ansible-navigator` | `/usr/bin/ansible-navigator` | 26.8.0 |
| `ansible-lint` | `/usr/bin/ansible-lint` | 26.8.0 (uses ansible-core 2.16.19) |
| EE image `ee-supported-rhel9:latest` | local podman store (AAP-trial leftover) | 2.48 GB, AAP 2.7 tag |

## The concept in one paragraph

`ansible-playbook` runs ansible from the host, against host-installed
collections. `ansible-navigator` runs ansible **inside a container
image** — the execution environment — which pins the ansible-core
version and the collection set, exactly like an AAP job template does.
Everything else (your repo, your inventory, your vault) must be made
visible inside that container, which is where the gotchas live.

## Gotcha 1 — the registry pull you didn't ask for

A bare `ansible-navigator run playbook.yml` starts with:

```
Execution environment pull policy:    tag
Execution environment pull needed:    True
Running the command: podman pull registry.redhat.io/...
Error: ... invalid username/password: unauthorized: Please login to
the Red Hat Registry using your Customer Portal credentials.
```

Two things are happening:

1. The default EE image (`ee-supported-rhel9`) is not on the host, or
2. it **is** on the host, but the default pull policy is `tag`, which
   contacts the registry on every run to check the tag — and
   `registry.redhat.io` requires Red Hat service-account credentials
   (not your host subscription, not AnsibleFest-style anonymous pulls).

In this lab the image is **already local** (pulled during the AAP
trial), so the fix is to stop navigator re-pulling a tag it already
has. That is what the committed project config does:

```yaml
# ansible-navigator.yml (repo root — picked up automatically)
ansible-navigator:
  execution-environment:
    image: registry.redhat.io/ansible-automation-platform-27/ee-supported-rhel9:latest
    pull:
      policy: missing      # only pull when the image is NOT local
```

Pull policies worth knowing:

| Policy | Behaviour |
|---|---|
| `tag` (default) | Check the registry on every run; pull if the remote tag moved. Needs auth. |
| `missing` | Pull only if the image is absent locally. No registry contact on normal runs. |
| `never` | Never pull; fail if the image is missing. Strictest — good for reproducibility once you pin versions. |

If you ever genuinely want fresh EE content, log the podman store in
once (a [Registry Service Account](https://access.redhat.com/RegistryAuthentication)
is the credential meant for this; do NOT use your Customer Portal web
password):

```bash
podman login registry.redhat.io
Username: <service-account-name>
Password: <service-account-token>
```

After that, `pull policy: tag` works too. But for day-to-day learning
runs, `missing` + the local image is the zero-friction path.

## Gotcha 2 — the vault password is invisible inside the EE

The second failure on the first run was:

```
[WARNING]: Error getting vault password file (default): The vault
password file /home/runner/.vault_pass was not found
```

Inside the EE, `~` is `/home/runner` — the navigator convention for its
in-container user. Our `ansible.cfg` says
`vault_password_file = ~/.vault_pass`, which resolves against the EE's
HOME and finds nothing. The host file must be **mounted into the EE**
at the path ansible will look for:

```yaml
    volume-mounts:
      - src: /home/svc_ansible/.vault_pass
        dest: /home/runner/.vault_pass
        options: Z          # SELinux relabel; harmless while permissive
```

With both settings in the committed `ansible-navigator.yml`, a plain

```bash
ansible-navigator run playbooks/hostinfo.yml -e target_host=all
```

works with no extra flags (verified: full run, all tasks ok, vaulted
`group_vars` decrypted, report written).

## What is mounted, and what is not

- The **current working directory is mounted at the same path** — so
  `ansible.cfg` (inventory = ./inventory), the repo roles, and
  group_vars all resolve as normal.
- `$HOME` is **not** mounted wholesale. Anything your playbook needs
  from the host home directory must be volume-mounted explicitly.
  `hostinfo.yml` runs fine because its host-facing work is delegated to
  admin1; a playbook that opens SSH connections *from the EE itself*
  would need `~/.ssh` (and probably the known_hosts) mounted the same
  way as the vault file. Add mounts, don't assume.
- Writing output: paths under the mounted CWD or absolute paths that
  exist on the host (e.g. `/linuxdb/...` via delegated tasks) behave as
  expected.

## Modes: TUI vs stdout

- Default mode is the **interactive TUI** — nice for exploring task
  output with `:doc` and `:collections` while a run streams.
- `:w`/`:esc`-style keybindings aside, for anything scripted or logged
  use `-m stdout`, which behaves like classic `ansible-playbook` and is
  what the cron-era commands would map to.

## Handy learning subcommands

```bash
ansible-navigator doc ansible.builtin.copy -m stdout   # module docs, from the EE's collection set
ansible-navigator collections -m stdout                # what the EE actually ships
ansible-navigator images                               # inspect local EEs
ansible-navigator settings --effective -m stdout       # dump the resolved config (proves ansible-navigator.yml loaded)
ansible-navigator replay <job-artifact>                # replay a saved run
```

## ansible-lint

Two ways to lint; they are not equivalent here:

### 1. The local binary (works today)

```bash
ansible-lint playbooks/hostinfo.yml        # one playbook
ansible-lint                               # whole repo (roles/, playbooks/)
ansible-lint --offline playbooks/          # skip schema/network checks
```

ansible-lint 26.8.0 is installed and runs against the host's
ansible-core 2.16.19. First real finding it surfaced in this repo:
short module names in `roles/hostinfo/tasks/report.yml` —
`fqcn[action-core]` on `copy`, `shell`, `debug` ("Use
`ansible.builtin.copy` instead"). Expect a batch of FQCN findings if
you lint the whole repo: the fleet roles were written before FQCN
became the default habit. Fix incrementally, or set an
`.config/ansible-lint.yml` with `exclude_paths`/skip_list while
learning — both are legitimate.

### 2. Through navigator (`ansible-navigator lint`) — needs a different EE

```
$ ansible-navigator lint playbooks/hostinfo.yml -m stdout
[dumb-init] ansible-lint: No such file or directory
```

The `ee-supported-rhel9` EE **does not ship ansible-lint** — it is a
runtime EE, not a dev-tools EE. Two options:

- lint with the local binary (option 1), or
- point navigator at a dev-tools EE for lint runs:

```bash
ansible-navigator lint playbooks/ \
  --eei ghcr.io/ansible/community-ansible-dev-tools:latest \
  --pull-policy missing -m stdout
```

(that image is also already present in admin1's podman store from the
trial era).

The rule of thumb: **run** with the runtime EE, **lint** with the
dev-tools EE or the local binary — and remember the versions differ,
which is exactly the class of drift navigator exists to prevent for
runs.

## When this matters for AAP

An AAP job template runs the playbook in the project's EE under the
controller's settings. Practising with navigator against the *same*
EE image the AAP controller used (`ee-supported-rhel9:latest`, AAP 2.7
tag) means what works locally reproduces what AAP did — same core
version, same collections — minus the controller's own plumbing.
