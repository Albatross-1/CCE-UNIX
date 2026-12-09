#!/usr/bin/env bash
# KISA U-44 tftp, talk 서비스 비활성화
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='tftp, talk 서비스 비활성화'

cce_check() {

    local names='tftp|tftpd-hpa|in\.tftpd|talk|ntalk|in\.talkd|in\.ntalkd'
    cce_network boot && cce_service "$names" 'udp' '69|517|518' || return

    local result=pass
    cce_legacy_services /etc 'tftp|talk|ntalk' tftp_talk.service fail
    cce_service_present && result=fail
    cce_record tftp_talk.service 'systemctl, ss, inetd/xinetd' 'tftp/talk/ntalk 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, UDP 리스너 ${#service_sockets[@]}개" "$result"
}

cce_run_check "$@"
