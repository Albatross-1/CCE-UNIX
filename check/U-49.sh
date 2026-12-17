#!/usr/bin/env bash
# KISA U-49 DNS 보안 버전 패치
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='DNS 보안 버전 패치'
cce_criterion='DNS 보안 패치 기준'

cce_check() {
    # 53번 포트 일반 검색 시 systemd-resolved 오탐 방지를 위해 BIND 유닛/프로세스만 확인
    cce_network boot && cce_service 'named|bind9' 'tcp|udp' '0' || return

    if ! cce_service_present; then
        cce_record dns.version 'systemctl, ss' 'DNS(BIND) 미사용 또는 최신 패치' 'BIND 서비스 비활성' pass
        return
    fi

    local ver= updates= rc=0
    if command -v named >/dev/null 2>&1; then
        ver=$(cce_cmd named -v || true)
    fi

    if command -v dnf >/dev/null 2>&1; then
        updates=$(cce_cmd dnf -q check-update bind) || rc=$?
        if (( rc == 100 )) && [[ -n $updates ]]; then
            cce_record dns.version 'dnf check-update' '최신 보안 패치 적용' "업데이트 필요: ${updates//$'\n'/; }" fail
            return
        fi
    elif command -v apt >/dev/null 2>&1; then
        updates=$(cce_cmd apt list --upgradable | grep -E '^bind9/' || true)
        if [[ -n $updates ]]; then
            cce_record dns.version 'apt list --upgradable' '최신 보안 패치 적용' "업데이트 필요: ${updates//$'\n'/; }" fail
            return
        fi
    fi

    cce_manual dns.version 'named -v' "BIND 구동 중(${ver:-버전 확인 필요}); 최신 보안 권고 패치 여부 수동 확인 필요"
}

cce_run_check "$@"
