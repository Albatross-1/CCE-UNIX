#!/usr/bin/env bash
CODE=U-14
TITLE='root 홈과 PATH 디렉터리 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "점검에서 찾은 디렉터리의 소유권과 권한을 제한합니다.",
  "impact": "root 로그인이나 관리자 작업에 쓰이는 경로의 소유권과 쓰기 권한이 달라집니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
