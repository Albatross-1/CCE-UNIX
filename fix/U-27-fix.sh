#!/usr/bin/env bash
CODE=U-27
TITLE='r 계열 신뢰 파일 제한'
FIX_METADATA='{
  "mode": "auto",
  "description": "신뢰 파일의 권한을 제한하고 + 신뢰 항목을 비활성화합니다.",
  "impact": "rlogin·rsh·rexec의 신뢰 기반 접속이 차단될 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
