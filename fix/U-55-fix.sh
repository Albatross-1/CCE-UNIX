#!/usr/bin/env bash
CODE=U-55
TITLE='FTP 계정 셸 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "로컬 ftp 계정의 로그인 셸을 배포판에 설치된 nologin 또는 false로 바꾸세요. FTP 익명 또는 서비스 계정 사용 여부를 먼저 확인하세요.",
  "impact": "ftp 계정의 대화형 로그인과 셸을 검사하는 FTP 인증이 달라질 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "nologin",
      "format": "절대 경로",
      "description": "대상 호스트에서 확인한 nologin 또는 false의 경로",
      "example": "/usr/sbin/nologin",
      "required": true
    },
    {
      "name": "original-shell",
      "format": "절대 경로",
      "description": "변경 전 getent passwd ftp에 기록된 셸",
      "example": "/bin/bash",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "usermod",
    "--shell",
    "<nologin>",
    "ftp"
  ],
  "rollback_command": [
    "sudo",
    "usermod",
    "--shell",
    "<original-shell>",
    "ftp"
  ],
  "platform_commands": [
    {
      "platform": "Debian/Ubuntu",
      "command_template": [
        "sudo",
        "usermod",
        "--shell",
        "/usr/sbin/nologin",
        "ftp"
      ],
      "rollback_command": [
        "sudo",
        "usermod",
        "--shell",
        "<original-shell>",
        "ftp"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux",
      "command_template": [
        "sudo",
        "usermod",
        "--shell",
        "/sbin/nologin",
        "ftp"
      ],
      "rollback_command": [
        "sudo",
        "usermod",
        "--shell",
        "<original-shell>",
        "ftp"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
