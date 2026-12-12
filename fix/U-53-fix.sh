#!/usr/bin/env bash
CODE=U-53
TITLE='FTP 서비스 정보 노출 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 FTP 서버의 vsftpd ftpd_banner 또는 ProFTPD ServerIdent를 확인하고 제품명과 버전이 없는 문구를 설정하세요. 대상 데몬의 설정을 사전에 검증하고 반영 후 실제 접속으로 확인하세요. 복구 후에도 설정을 다시 반영하세요.",
  "impact": "FTP 접속 배너가 바뀝니다.",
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
