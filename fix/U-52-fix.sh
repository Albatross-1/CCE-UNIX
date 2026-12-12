#!/usr/bin/env bash
CODE=U-52
TITLE='Telnet 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "Telnet 유닛과 표준 슈퍼서버 설정을 비활성화합니다.",
  "impact": "Telnet 접속이 중단됩니다. 적용 전 관리자 SSH 접근을 확인하세요.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3

fix_main "$@"
