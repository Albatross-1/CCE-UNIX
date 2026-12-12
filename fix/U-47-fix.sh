#!/usr/bin/env bash
CODE=U-47
TITLE='스팸 메일 릴레이 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "Postfix는 mynetworks의 전체 IPv4/IPv6 허용을 제거하고 무조건 permit보다 앞에 reject_unauth_destination 또는 동등한 거부 규칙을 두세요. Sendmail은 promiscuous_relay를 제거하고 access 정책을, Exim은 유효 ACL의 릴레이 제한을 확인하세요. 설정을 검사하고 반영한 뒤 외부 릴레이 거부와 정상 송신을 확인하세요.",
  "impact": "승인된 중계 경로가 빠지면 정상 메일이 거부될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/postfix/main.cf",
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
