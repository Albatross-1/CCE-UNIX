#!/usr/bin/env bash
# Run only in a disposable amazonlinux:2023 container with pam installed.
set -euo pipefail
[[ -f /.dockerenv && $(rpm -E '%{amzn}') == 2023 ]] || exit 2
if command -v authselect; then exit 2; fi
mkdir -p /run/lock
files=(/etc/security/faillock.conf /etc/pam.d/{system-auth,password-auth})
sha256sum "${files[@]}" > /tmp/u03.before
fix=(bash fix/U-03-fix.sh)
if "${fix[@]}" --apply >/dev/null; then exit 1; fi
sha256sum -c /tmp/u03.before
"${fix[@]}" --apply --accept-access-impact > /tmp/u03.json || { cat /tmp/u03.json; exit 1; }
bash check/U-03.sh >/dev/null
echo 'check 0'
sha256sum "${files[@]}" > /tmp/u03.after
"${fix[@]}" --apply --accept-access-impact >/dev/null
sha256sum -c /tmp/u03.after
id=$(python3 -c 'import json;print(json.load(open("/tmp/u03.json"))["backup_id"])')
"${fix[@]}" --rollback --backup-id "$id" >/dev/null
sha256sum -c /tmp/u03.before
