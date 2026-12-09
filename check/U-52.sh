#!/usr/bin/env bash
# KISA U-52 Telnet 서비스 비활성화
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='Telnet 서비스 비활성화'

cce_check() {

    cce_network boot && cce_service 'telnet|telnetd|in\.telnetd' 'tcp' '23' || return

    local result=pass
    cce_legacy_services /etc 'telnet|telnetd|in\.telnetd' telnet.service fail
    cce_service_present && result=fail
    cce_record telnet.service 'systemctl, ss, inetd/xinetd' 'Telnet 서비스 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, 23/tcp 리스너 ${#service_sockets[@]}개" "$result"
}

cce_run_check "$@"
