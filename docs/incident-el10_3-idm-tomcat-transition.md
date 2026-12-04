# Incident: RHEL 10.3 IdM / Tomcat 9→10.1 transition — and the systemd `Requires=` that kept it broken

**Date:** opened 10 Nov 2026 · recurred 26 Nov · root-caused and closed 4 Dec 2026
**Affected:** idm1 (single-master IdM server: Dogtag PKI 11.9, Tomcat 10.1.61, IPA 4.13.4)
**Impact:** IdM patch run failed at the package boundary; CA down for days after a reboot;
`ipa-server-upgrade` unrunnable for weeks · **Status:** resolved 4 Dec 2026

## Part 1 — the transition itself (10 Nov 2026)

The nightly `patch-idm-serial` run hit the RHEL 10.3 AppStream boundary where Dogtag PKI
moves from the `tomcat9` compat package to Tomcat 10.1 (`tomcat9` is supported only until
Nov 2026 / RHEL 10.3). Plain `dnf update` cannot cross that boundary — the documented
transition is a swap:

```bash
dnf swap tomcat9 tomcat --allowerasing
```

A second trap in the same window: `krb5-server` updated while `ipa-server` was held back,
producing an `ipadb.so` / `kdb_function_table` signature mismatch that took the KDC down
after the post-patch reboot. The full symptom ladder and the pinning workaround are
recorded in the KNOWN ISSUE note in [`playbooks/patching_idm_serial.yml`](../playbooks/patching_idm_serial.yml).

## Part 2 — the recovery night that planted a landmine (23 Nov 2026)

During follow-up troubleshooting of the boot-ordering behaviour, hand-made systemd
drop-ins were created for three units — `krb5kdc`, `kadmin`, and
`pki-tomcatd@pki-tomcat` — to make them come up after the Directory Server:

```bash
for u in krb5kdc.service kadmin.service pki-tomcatd@pki-tomcat.service; do
    mkdir -p /etc/systemd/system/$u.service.d
    printf '[Unit]\nAfter=dirsrv@LAB-EXAMPLE-COM.service\nRequires=dirsrv@LAB-EXAMPLE-COM.service\n...' \
        > /etc/systemd/system/$u.service.d/99-ipa-order.conf
done
```

That fixed the boot symptom and looked harmless. It was not. Two forensic details from
the later investigation:

- the drop-ins were written while the fleet-wide CIS L1 remediation umask (`027`) was in
  effect, so they landed as `0640` — systemd logs a *"Configuration file ... is marked
  world-inaccessible"* warning on every unit load. That warning later became the canary
  that the drop-ins were **not** installer-generated (the stock IPA drop-in, `ipa.conf`,
  dates from install day and is `0644`).
- `Requires=` does more than `After=`. It **propagates stops**.

## Part 3 — the recurrence (26 Nov → 4 Dec 2026)

After the 26 Nov reboot the CA never came back with the stack. On 4 Dec, `ipactl start`
aborted and left `krb5kdc`, `kadmin` and `pki-tomcatd` stopped:

```
IPA server upgrade failed: Inspect /var/log/ipaupgrade.log ...
RemoteRetrieveError: HTTPSConnectionPool(host='idm1...', port=8443):
  Max retries exceeded with url: /ca/rest/account/login
  (Caused by ... Connection refused)
```

Manual restarts of the CA returned it to health (`/ca/admin/ca/getStatus` → running), but
every re-run of `ipa-server-upgrade` — required because `ipactl start` runs it as a
pre-step and treats its failure as fatal — died the same way. The CA was repeatedly found
stopped seconds after being started.

### Diagnosis

The decisive evidence was correlating three logs:

1. **`ipaupgrade.log`** — the upgrade's own service choreography. It starts the CA before
   its CA REST steps, and at one point runs its routine
   `systemctl stop dirsrv` / `start dirsrv` cycle. It **never** issues a stop of
   `pki-tomcatd`.
2. **`journalctl`** — yet systemd showed `Stopping pki-tomcatd@pki-tomcat.service` at the
   same second as that dirsrv stop, with the CA stopped *before* dirsrv. That ordering is
   the signature of **dependency stop propagation**: when a unit is explicitly stopped,
   systemd first stops the units that `Require=` it.
3. **Shell history + file forensics** — `grep ipa-order /root/.bash_history` found the
   drop-in creation command from 23 Nov, and `stat` showed `0640` / 23 Nov mtime on the
   drop-in vs `0644` / install-day mtime on the stock `ipa.conf`.

Root cause: **`Requires=dirsrv` in the hand-made drop-ins propagated dirsrv stops into
the KDC, kadmin, and the CA.** The upgrade's own dirsrv restart cycle killed the CA it
needed, and every upgrade attempt failed on a CA it had just verified running.

## Resolution (4 Dec 2026)

Change `Requires=` → `Wants=` on all three drop-ins, fix the perms, reload:

```bash
for u in krb5kdc.service kadmin.service pki-tomcatd@pki-tomcat.service; do
    sed -i 's/^Requires=/Wants=/' /etc/systemd/system/$u.service.d/99-ipa-order.conf
    chmod 644 /etc/systemd/system/$u.service.d/99-ipa-order.conf
done
systemctl daemon-reload
```

- `Wants=` keeps the **pull-in** (starting KDC/kadmin/CA at boot still starts dirsrv) and,
  with `After=`, the boot ordering is unchanged — but stops no longer propagate.
- The originals were backed up first (`/root/dropin-backup-<ts>/`).

With the CA started and the propagation gone, `ipa-server-upgrade` **succeeded on the
first attempt** after weeks of failures, `ipactl start` brought all nine services up, and
a full `ipa-healthcheck` returned 397 checks with zero failures (the only warnings are
the known umask-027 permission-check skips from the CIS L1 remediation).

The corrected drop-ins are now codified as
[`roles/idm_systemd_ordering`](../roles/idm_systemd_ordering/README.md), whose
verification task fails the play if any drop-in regresses to `Requires=`.

## Lessons

- **`Requires=` propagates stops; `Wants=` does not.** For "must start after X, must not
  run without X" the correct pair is usually `After=` + `Wants=`. Reserve `Requires=`
  for dependencies whose *failure* should take the dependent down with them.
- **Incident fixes become config drift.** The drop-in was created under pressure at
  22:00 during a recovery night and never codified — three weeks later it was the root
  cause of a *new* outage. Anything hand-edited on a host during an incident should be
  captured in the automation repo before the incident is closed.
- **Correlate the requester, not just the victim.** "Something stopped my service" is
  ambiguous until you line up the unit journal against the log of whatever was driving
  systemctl at that moment. Stop propagation is invisible in either log alone.
- **Odd file metadata is a fingerprint.** The `0640` perms + systemd's
  *world-inaccessible* warning instantly distinguished a hand-made drop-in from a
  stock one — a side effect of the CIS umask remediation doing exactly its job.
- **Recovery loops are legitimate.** `ipa-server-upgrade` is resumable; the standard
  recovery pattern is start-CA → re-run-upgrade → repeat. That pattern would never have
  converged here, because each pass re-killed the CA — which is what forced the search
  for the stop source.

## Red Hat references

- [systemd.unit(5) — Requires=, Wants=, BindsTo=](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html#Requires=)
  — the dependency semantics behind the root cause
- [Updating IdM packages (RHEL 10 docs)](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/installing_identity_management/update-downgrade-ipa)
  — the supported IdM update procedure and minor-version stepping rule
- [Introducing Apache Tomcat 10.1 in RHEL 10](https://developers.redhat.com/articles/2026/04/23/introducing-apache-tomcat-101-rhel-10)
  — the boundary that started this incident chain; see also the sibling report
  [RHEL 10.3 container networking](incident-el10_3-container-networking.md) from the
  same release
