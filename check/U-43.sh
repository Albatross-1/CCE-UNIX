#!/usr/bin/env bash
# KISA U-43 NIS, NIS+ 점검
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='NIS, NIS+ 점검'

cce_check() {
    local nis_names='ypserv|ypbind|ypxfrd|yppasswdd|rpc\.yppasswdd|rpc\.ypupdated|nis|nisplus|nisd|rpc\.nisd|nis_cachemgr'
    local etc=${ETC_DIR:-/etc} proc= name nss_sources= compat= result=pass network=미확인
    local binding=조회도구없음 output rc directory file
    local -a modules=() roots=()
    cce_root || return

    if cce_network boot && cce_service "$nis_names" 'tcp|udp' '0'; then
        network="활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, 리스너 ${#service_sockets[@]}개"
        if cce_service_present; then result=fail; fi
    fi
    output=$(cce_cmd pgrep -lx "$nis_names") && proc=$output
    rc=$?
    if [[ $rc != 0 && $rc != 1 ]]; then
        cce_manual nis.process pgrep '관련 프로세스를 확인하지 못했습니다.'
    fi
    if [[ -n $proc ]]; then result=fail; fi
    cce_record nis.service 'systemctl, ss, pgrep' 'NIS/NIS+ 비활성' "$network, 프로세스 ${proc:-없음}" "$result"

    if [[ -r $etc/nsswitch.conf ]] && nss_sources=$(awk '
        { sub(/#.*/, ""); gsub(/\[[^]]*\]/, "") }
        match($0, /^[[:space:]]*[^:#]+:/) {
            database=substr($0,1,RLENGTH-1); gsub(/[[:space:]]/,"",database)
            count=split(substr($0,RLENGTH+1), sources, /[[:space:]]+/)
            for (i=1; i<=count; i++)
                if (sources[i] == "nis" || sources[i] == "nisplus") print database ":" sources[i]
        }' "$etc/nsswitch.conf"); then
        if grep -Eq '^[[:space:]]*[+-]' "$etc"/{passwd,group,shadow} 2>/dev/null; then
            compat='NIS 호환 + 또는 - 항목 발견'
        fi
        if [[ -n $nss_sources$compat ]]; then
            cce_manual nis.nsswitch "$etc/nsswitch.conf" "${nss_sources:-}${compat:+ $compat}" nis_reference_requires_review
        else
            cce_record nis.nsswitch "$etc/nsswitch.conf" 'NIS 참조 없음' '없음' pass
        fi
    else
        cce_manual nis.nsswitch "$etc/nsswitch.conf" 'NSS 계정 조회 설정을 확인하지 못했습니다.'
    fi

    IFS=: read -r -a roots <<< "${NIS_LIB_DIRS:-/lib:/lib64:/usr/lib:/usr/lib64}"
    for directory in "${roots[@]}"; do
        for file in "$directory"/libnss_nis{,plus}.so.* "$directory"/*/libnss_nis{,plus}.so.*; do
            [[ ! -f $file ]] || modules+=("${file##*/}")
        done
    done
    local module_names=
    if (( ${#modules[@]} )); then module_names=$(printf '%s\n' "${modules[@]}" | sort -u | paste -sd, -); fi
    cce_record nis.module 'libnss_nis, libnss_nisplus' 'NSS 모듈 설치 여부' "${module_names:-없음}" pass

    if command -v ypwhich >/dev/null; then
        if output=$(LC_ALL=C timeout 8 ypwhich 2>&1) && [[ -n $output ]]; then
            cce_record nis.binding ypwhich '바인딩 없음' "확인됨: ${output:0:128}" fail
            return
        elif [[ $output =~ [Dd]omain[[:space:]](not[[:space:]]bound|not[[:space:]]set) ||
                $output =~ [Yy]pbind[[:space:]](is[[:space:]])?not[[:space:]]running ]]; then
            binding=없음
        else
            cce_manual nis.binding ypwhich 'NIS 바인딩 상태를 확인하지 못했습니다.'
            return
        fi
    fi
    cce_record nis.binding ypwhich '바인딩 상태' "$binding" pass
}

cce_run_check "$@"
