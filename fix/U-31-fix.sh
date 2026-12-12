#!/usr/bin/env bash
CODE=U-31
TITLE='홈 디렉터리 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "전용 홈의 소유권을 계정과 일치시키고 그룹·기타 쓰기 권한을 제거합니다.",
  "impact": "다른 사용자가 홈 경로에 쓰던 작업이 중단될 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
