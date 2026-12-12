#!/usr/bin/env bash
CODE=U-32
TITLE='홈 디렉터리 존재 여부'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "로그인용 계정의 등록된 홈 경로가 실제로 존재하는지 확인하세요. 승인된 기존 디렉터리로 등록을 바로잡거나, 올바른 등록 경로에 승인된 소유자와 모드로 홈을 생성하세요.",
  "impact": "사용자 로그인과 SSH 공개키, 애플리케이션의 홈 경로 참조가 달라질 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "home",
      "format": "절대 경로",
      "description": "사용자에게 승인된 기존 홈 디렉터리",
      "example": "/home/operator",
      "required": true
    },
    {
      "name": "original-home",
      "format": "경로",
      "description": "변경 전 계정에 등록된 홈 경로",
      "example": "/srv/operator",
      "required": true
    },
    {
      "name": "account",
      "format": "계정명",
      "description": "점검에서 확인한 로컬 로그인 계정",
      "example": "operator",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "usermod",
    "--home",
    "<home>",
    "--",
    "<account>"
  ],
  "rollback_command": [
    "sudo",
    "usermod",
    "--home",
    "<original-home>",
    "--",
    "<account>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
