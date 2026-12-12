#!/usr/bin/env bash
CODE=U-54
TITLE='암호화되지 않는 FTP 서비스 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "미사용 FTP는 중지하세요. 계속 사용하는 vsftpd는 ssl_enable, force_local_logins_ssl, force_local_data_ssl을 YES로 설정하고, ProFTPD는 mod_tls와 TLSRequired on을 사용하세요. 대상 데몬의 설정을 사전에 검증하고 반영 후 실제 접속으로 확인하세요. 복구 후에도 설정을 다시 반영하세요.",
  "impact": "평문 FTP만 지원하는 클라이언트가 접속할 수 없게 됩니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/vsftpd.conf",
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
      "platform": "Debian/Ubuntu (vsftpd)",
      "command_template": [
        "sudoedit",
        "/etc/vsftpd.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/vsftpd.conf"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux (vsftpd)",
      "command_template": [
        "sudoedit",
        "/etc/vsftpd/vsftpd.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/vsftpd/vsftpd.conf"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
