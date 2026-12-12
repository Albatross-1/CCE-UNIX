#!/usr/bin/env bash
CODE=U-17
TITLE='시스템 시작 스크립트 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "시작 스크립트의 소유자를 root로 맞추고 기타 쓰기 권한을 제거합니다.",
  "impact": "서비스 설정을 수정하는 기존 운영 계정의 파일 접근 권한이 달라질 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
