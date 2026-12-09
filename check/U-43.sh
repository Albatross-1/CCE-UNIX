#!/usr/bin/env bash
# KISA U-43 NIS, NIS+ 점검
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='NIS, NIS+ 점검'

cce_check() {

    local nis_names='ypserv|ypbind|ypxfrd|yppasswdd|rpc\.yppasswdd|rpc\.ypupdated|nis'
    cce_network boot && cce_service "$nis_names" 'tcp|udp' '0' || return

    local proc= name nss_file=/etc/nsswitch.conf nss_sources compat_entries result=pass
    for name in ypserv ypbind ypxfrd yppasswdd rpc.yppasswdd rpc.ypupdated; do
        cce_cmd pgrep -x "$name" >/dev/null && proc+="${proc:+,}$name"
    done
    if [[ ! -r $nss_file ]]; then
        cce_manual nis.nsswitch "$nss_file" 'NSS 계정 조회 설정을 읽지 못했습니다.'
        return
    fi

    nss_sources=$(awk '
        {
            sub(/#.*/, "")
            line=$0
            sub(/^[[:space:]]*/, "", line)
        }
        line ~ /^(passwd|group|shadow|netgroup|passwd_compat|group_compat|shadow_compat)[[:space:]]*:/ {
            split(line, parts, ":")
            database=parts[1]
            sub(/[[:space:]]+$/, "", database)
            count=split(parts[2], sources, /[[:space:]]+/)
            for (i=1; i<=count; i++)
                if (sources[i] == "nis" || sources[i] == "nisplus" || sources[i] == "compat")
                    print database ":" sources[i]
        }
    ' "$nss_file") || {
        cce_manual nis.nsswitch "$nss_file" 'NSS 계정 조회 설정을 분석하지 못했습니다.'
        return
    }

    if grep -Eq '^[[:space:]]*[+-]' /etc/passwd /etc/group /etc/shadow 2>/dev/null; then
        compat_entries='NIS 호환 + 또는 - 항목 발견'
    else
        compat_entries=
    fi

    if [[ -n $proc ]] || cce_service_present ||
       grep -Eq ':(nis|nisplus)$' <<< "$nss_sources" ||
       [[ -n $compat_entries ]]; then
        result=fail
    fi

    cce_record nis.service 'systemctl, ss, pgrep' 'NIS/NIS+ 서비스 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, 프로세스 ${proc:-없음}" "$result"
    if grep -Eq ':(nis|nisplus)$' <<< "$nss_sources" || [[ -n $compat_entries ]]; then
        cce_record nis.nsswitch "$nss_file, /etc/passwd, /etc/group, /etc/shadow" \
            '계정 조회의 NIS/NIS+ 사용 없음' "${nss_sources:-}${compat_entries:+ $compat_entries}" fail
    else
        cce_record nis.nsswitch "$nss_file" '계정 조회의 NIS/NIS+ 사용 없음' "${nss_sources:-NIS 소스 없음}" pass
    fi
}

cce_run_check "$@"
