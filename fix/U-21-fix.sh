#!/usr/bin/env bash
CODE=U-21
TITLE='/etc/(r)syslog.conf 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "syslog와 rsyslog 설정 파일의 소유자와 권한을 조정합니다.",
  "impact": "대상 설정 파일의 소유자와 모드가 바뀔 수 있습니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
