#!/usr/bin/env bash
CODE=U-36
TITLE='r 계열 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "업무에서 사용하지 않는 rlogin·rsh·rexec를 비활성화합니다.",
  "impact": "r 계열 서비스를 쓰는 접속과 백업·스케줄 작업이 중단될 수 있습니다. 동의는 업무 미사용 확인을 포함합니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3
FIX_CHECK_ARGS=(--unused)

fix_main "$@"
