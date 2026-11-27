#!/usr/bin/env bash
# KISA U-61 SNMP Access Control 설정
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux config net ip snmp || exit 2

readonly cce_title='SNMP Access Control 설정'

check_snmp_access() {
    local index result observed
    for index in "${!snmp_hosts[@]}"; do
        result=fail
        observed='출발지 제한 미확인'
        if cce_restricted_source "${snmp_hosts[index]}"; then
            result=pass
            observed='출발지 제한'
        fi
        cce_record snmp.source "${snmp_community_sources[index]}" '특정 호스트 또는 네트워크에서만 접근' "$observed" "$result"
    done
    for index in "${!snmp_users[@]}"; do
        result=fail
        [[ ${snmp_levels[index]} != auth && ${snmp_levels[index]} != priv ]] || result=pass
        cce_record snmp.vacm "${snmp_user_sources[index]}" '인증된 v3 사용자별 접근 정책' "요구 보안 수준=${snmp_levels[index]}" "$result"
    done
    if (( ${#snmp_hosts[@]} == 0 && (${#snmp_users[@]} == 0 || ${#snmp_legacy[@]} > 0) )); then
        cce_manual snmp.access snmpd.conf '접근 정책과 출발지 매핑을 확인해야 합니다.'
    fi
}

cce_check() {
    snmp_each check_snmp_access
}

cce_run_check "$@"
