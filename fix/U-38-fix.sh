#!/usr/bin/env bash
CODE=U-38
TITLE='DoS 취약 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "echo·discard·daytime·chargen을 비활성화합니다.",
  "impact": "레거시 진단 프로토콜을 쓰는 접속이 중단됩니다. NTP·DNS·SNMP는 수정하지 않습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3

fix_main "$@"
