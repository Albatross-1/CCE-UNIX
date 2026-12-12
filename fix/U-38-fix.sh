#!/usr/bin/env bash
CODE=U-38
TITLE='DoS 취약 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "echo·discard·daytime·chargen을 비활성화합니다.",
  "impact": "레거시 진단 프로토콜을 쓰는 접속이 중단됩니다. NTP·DNS·SNMP는 수정하지 않습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": [{"name":"allow-services","format":"csv","description":"점검에 허용할 서비스 목록","example":"chronyd,systemd-resolved","required":false}]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3

fix_option() {
    [[ $1 == --allow-services && $# -ge 2 && ${#FIX_CHECK_ARGS[@]} == 0 &&
       $2 =~ ^[A-Za-z0-9@._-]+(,[A-Za-z0-9@._-]+)*$ ]] || die '사용법: --allow-services 이름,이름'
    FIX_CHECK_ARGS=("$1" "$2")
    OPTION_USED=2
}

fix_main "$@"
