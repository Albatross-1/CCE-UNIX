#!/usr/bin/env bash
CODE=U-57
TITLE='FTP root 계정 접근 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 FTP 데몬에서 root가 거부되는지 확인하세요. vsftpd는 실제 사용되는 거부 목록과 userlist_enable·userlist_deny 및 PAM 목록을 확인하세요. ProFTPD는 RootLogin off를 적용하세요. 복구 후에도 설정을 다시 반영하세요.",
  "impact": "root를 쓰던 FTP 작업이 차단됩니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/ftpusers",
      "required": true
    },
    {
      "name": "backup",
      "format": "절대 경로",
      "description": "변경 전에 cp -a로 보관한 원본 파일",
      "example": "/root/cce-backup/example.conf",
      "required": true
    }
  ],
  "command_template": [
    "sudoedit",
    "<path>"
  ],
  "rollback_command": [
    "sudo",
    "cp",
    "-a",
    "--",
    "<backup>",
    "<path>"
  ],
  "platform_commands": [
    {
      "platform": "Debian/Ubuntu (vsftpd/PAM)",
      "command_template": [
        "sudoedit",
        "/etc/ftpusers"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/ftpusers"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux (vsftpd/PAM)",
      "command_template": [
        "sudoedit",
        "/etc/vsftpd/ftpusers"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/vsftpd/ftpusers"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
