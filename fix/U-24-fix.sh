#!/usr/bin/env bash
CODE=U-24
TITLE='환경변수 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "환경변수 파일의 소유권을 보정하고 그룹과 기타 쓰기 권한을 제거합니다.",
  "impact": "계정의 초기화 파일에 대한 그룹·기타 사용자 쓰기 권한이 제한됩니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
