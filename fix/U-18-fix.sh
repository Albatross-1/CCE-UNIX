#!/usr/bin/env bash
CODE=U-18
TITLE='/etc/shadow 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "shadow 파일의 소유자와 권한을 조치합니다. RedHat 계열 외 기본 정책은 점검입니다.",
  "impact": "shadow 그룹 읽기 권한이 제거되어 해당 권한에 의존하는 인증 구성이나 프로그램이 영향을 받을 수 있습니다.",
  "consent_flag": "--accept-shadow-group-impact",
  "inputs": [
    {"name": "policy-json", "format": "json-object", "description": "inspect 또는 enforce-0400 선택", "example": {"shadow_policy": "inspect"}, "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
