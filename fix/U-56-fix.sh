#!/usr/bin/env bash
CODE=U-56
TITLE='FTP 서비스 접근 제어'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "승인된 출발지 IP나 호스트만 FTP에 접속하도록 범위를 제한하세요. ProFTPD는 해당 설정 범위에서 Allow와 DenyAll을 확인하고 그 외에는 적용 중인 방화벽 정책으로 TCP 21 및 필요한 데이터 포트의 제한을 확인하세요.",
  "impact": "허용 목록에 없는 FTP 클라이언트와 데이터 채널이 차단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/proftpd/proftpd.conf",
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
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
