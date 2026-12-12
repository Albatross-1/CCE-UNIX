#!/usr/bin/env bash
CODE=U-25
TITLE='world writable 파일 점검'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "점검에서 보고한 파일의 사용자를 확인하고, 누구나 쓰기 권한이 필요한 예외가 아니면 other 쓰기 비트만 제거한 권한을 지정하세요.",
  "impact": "파일을 공유하던 일반 계정의 쓰기가 차단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/example.conf",
      "required": true
    },
    {
      "name": "mode",
      "format": "8진 권한",
      "description": "검토 후 사용할 최종 권한",
      "example": "0644",
      "required": true
    },
    {
      "name": "original-mode",
      "format": "8진 권한",
      "description": "변경 전에 stat으로 기록한 권한",
      "example": "4775",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "chmod",
    "--",
    "<mode>",
    "<path>"
  ],
  "rollback_command": [
    "sudo",
    "chmod",
    "--",
    "<original-mode>",
    "<path>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
