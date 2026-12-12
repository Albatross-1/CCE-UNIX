#!/usr/bin/env bash
CODE=U-30
TITLE='UMASK 설정 관리'
FIX_METADATA='{
  "mode": "auto",
  "description": "명시적인 숫자 UMASK에 022 비트를 추가합니다.",
  "impact": "새 로그인에서 생성하는 파일에 그룹·기타 쓰기 권한이 부여되지 않을 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3

fix_main "$@"
