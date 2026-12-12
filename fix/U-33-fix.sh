#!/usr/bin/env bash
CODE=U-33
TITLE='숨겨진 파일 및 디렉터리 검색 및 제거'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "점검 결과의 숨김 경로를 소유자 및 패키지와 대조하세요. 정상 프로필과 애플리케이션 설정은 유지하고 의심 항목 중 격리가 승인된 경로만 옮기세요.",
  "impact": "정상 숨김 파일을 옮기면 사용자 설정이나 프로그램 동작이 달라질 수 있습니다.",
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
      "name": "quarantine",
      "format": "절대 경로",
      "description": "관리자만 접근하는 보관 디렉터리 안의 사용되지 않은 경로",
      "example": "/root/cce-quarantine/item",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "mv",
    "-T",
    "--no-clobber",
    "--",
    "<path>",
    "<quarantine>"
  ],
  "rollback_command": [
    "sudo",
    "mv",
    "-T",
    "--no-clobber",
    "--",
    "<quarantine>",
    "<path>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
