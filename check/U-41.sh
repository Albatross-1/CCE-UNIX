#!/usr/bin/env bash
# KISA U-41 불필요한 automountd 제거
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='불필요한 automountd 제거'
cce_criterion='자동 마운트 서비스 비활성화 기준'

cce_check() {
    cce_network boot && cce_service 'autofs|automountd|automount' 'tcp|udp' '0' || return
    local proc= p result=pass
    for p in automount automountd; do
        if cce_cmd pgrep -x "$p" >/dev/null; then
            proc+="${proc:+,}$p"
        fi
    done
    if cce_service_present || [[ -n $proc ]]; then
        result=fail
    fi
    cce_record autofs.service 'systemctl, pgrep' 'autofs/automount 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, 프로세스 ${proc:-없음}" "$result"
}

cce_run_check "$@"
