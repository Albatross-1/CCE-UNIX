#!/usr/bin/env bash
CODE=U-37
TITLE='crontab 설정파일 권한 설정 미흡'
FIX_METADATA='{
  "mode": "auto",
  "description": "cron·at 파일과 디렉터리의 소유자와 권한을 조정합니다.",
  "impact": "실행 파일 및 설정에 대한 접근 권한이 바뀔 수 있습니다. Ubuntu crontab의 정상 setgid는 유지합니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
