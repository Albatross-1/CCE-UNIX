#!/usr/bin/env bash
CODE=U-44
TITLE='TFTP와 Talk 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "TFTP·talk·ntalk 유닛과 표준 슈퍼서버 설정을 비활성화합니다.",
  "impact": "TFTP 부팅 또는 파일 전송, talk 접속이 중단됩니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3

fix_main "$@"
