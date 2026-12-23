# idm_systemd_ordering — IdM systemd ordering drop-ins (stop-safe)

Deploys `/etc/systemd/system/<unit>.service.d/99-ipa-order.conf` for
the IdM units that must come up after the Directory Server:
`krb5kdc`, `kadmin`, and `pki-tomcatd@pki-tomcat`.

## Why this role exists (incident 2026-12-04, idm1)

During the recovery from the RHEL 10.3 IdM / Tomcat 9→10.1 transition
incident (10 Nov 2026), a follow-up outage night on 2026-11-23 left a
hand-made drop-in on the same three units:

```ini
[Unit]
After=dirsrv@LAB-EXAMPLE-COM.service
Requires=dirsrv@LAB-EXAMPLE-COM.service
```

`After=` gives ordering; **`Requires=` also propagates stops**. Any
explicit `systemctl stop dirsrv` — including the stop that
`ipa-server-upgrade` itself runs during its DS restart cycle — made
systemd stop the KDC, kadmin, and the CA first. Consequences on
idm1:

- `ipa-server-upgrade` failed on every attempt at the CA REST steps
  (`repair_profile_caIPAserviceCert` → `/ca/rest/account/login` →
  connection refused), because the CA it had just started was killed
  ~20 seconds earlier by the upgrade's own `stop dirsrv`.
- `ipactl start` aborted mid-way, leaving `krb5kdc` / `kadmin` /
  `pki-tomcatd` stopped and `ipa.service` in a failed state.
- The same propagation is a plausible contributor to the recurring
  "KDC down after reboot" symptoms in the Nov 2026 incidents.

## The fix

`Requires=` → `Wants=`:

- `Wants=` keeps the **pull-in** behaviour (starting KDC/kadmin/CA at
  boot still starts dirsrv if it is not running).
- Combined with `After=`, boot ordering is unchanged.
- `Wants=` does **not** propagate stops, so dirsrv restarts during
  upgrades or maintenance no longer take the other IdM services down.

The `ExecStartPre` loop waiting for port 389 to accept connections is
kept as extra boot insurance (it is what makes the units tolerant of
a slow DS start after reboot).

The original (Requires=) drop-ins from idm1 were backed up before the
fix to `/root/dropin-backup-20261204-1023/` on that host; the same
backup is embedded in the git history of the template comment if ever
needed.

## Usage

```bash
ansible-playbook playbooks/idm_systemd_ordering.yml
```

Idempotent: re-running converges and re-checks. A verification task
fails the play loudly if any drop-in still carries `Requires=` — this
is the exact regression that caused the outage, so it should never be
silently reintroduced.

## Variables

See `defaults/main.yml`. All overridable:

| Variable | Default | Purpose |
|---|---|---|
| `idm_systemd_ordering_units` | krb5kdc, kadmin, pki-tomcatd@pki-tomcat | Units getting the drop-in |
| `idm_systemd_ordering_dependency` | `dirsrv@LAB-EXAMPLE-COM.service` | DS instance referenced by `After=`/`Wants=` (instance name is realm-specific) |
| `idm_systemd_ordering_ds_port` | `389` | Port the `ExecStartPre` readiness loop probes |
| `idm_systemd_ordering_ds_wait_loops` | `60` | Readiness loop budget (iterations x 2s sleep) |
| `idm_systemd_ordering_dropin` | `99-ipa-order.conf` | Drop-in file name |

## Related

- Main README "Troubleshooting quick reference" — symptom row for the
  `RemoteRetrieveError` / `/ca/rest/account/login` upgrade failure.
- `roles/patching_idm` — the patching role whose nightly run crossed
  the Tomcat 9→10.1 boundary that started this incident chain.
