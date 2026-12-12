#!/usr/bin/env bash
CODE=U-67
TITLE='로그 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "로그 파일 소유자를 root로 맞추고 권한을 0644 이하로 제한합니다.",
  "impact": "root가 아닌 프로세스가 로그를 쓰거나 읽던 작업에 영향이 있을 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_evidence.sh" || exit 3
export CCE_FIX_ALL_LOG_EVIDENCE=1

fix_main "$@"
