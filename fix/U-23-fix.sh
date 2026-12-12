#!/usr/bin/env bash
CODE=U-23
TITLE='SUID, SGID, Sticky bit 설정 파일 점검'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "점검에서 보고한 특수 권한을 패키지 기본값 및 승인 목록과 대조하세요. 업무상 필요한 비트는 유지하고 불필요한 비트만 제거하세요.",
  "impact": "특수 권한으로 작동하던 프로그램이나 공유 디렉터리의 동작이 바뀔 수 있습니다.",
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
      "example": "0755",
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
