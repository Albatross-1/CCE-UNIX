#!/usr/bin/env bash
# KISA U-44 tftp, talk 서비스 비활성화
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='tftp, talk 서비스 비활성화'
cce_criterion='TFTP·Talk 서비스 비활성화 기준'

cce_check() {

    cce_service_rule U-44
    cce_network boot && cce_service "$CCE_UNIT_NAMES" "$CCE_PROTO" "$CCE_PORTS" || return

    local result=pass
    cce_legacy_services "${ETC_DIR:-/etc}" "$CCE_LEGACY_NAMES" tftp_talk.service fail
    cce_service_present && result=fail
    cce_record tftp_talk.service 'systemctl, ss, inetd/xinetd' 'tftp/talk/ntalk 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, UDP 리스너 ${#service_sockets[@]}개" "$result"
}

cce_run_check "$@"
