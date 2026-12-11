#!/usr/bin/env bash
CODE=U-22
TITLE='/etc/services 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "services 파일을 점검 기준 소유자와 권한으로 맞춥니다.",
  "impact": "services 파일의 소유자와 모드가 바뀔 수 있습니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
