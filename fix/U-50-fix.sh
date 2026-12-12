#!/usr/bin/env bash
CODE=U-50
TITLE='DNS Zone Transfer 설정'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "BIND의 전역 및 영역별 allow-transfer를 점검하세요. 보조 서버가 없으면 none, 있으면 승인 IP나 TSIG만 허용하고 any와 전체 대역을 제거하세요. named-checkconf 후 반영하고 복구 후에도 다시 반영하세요.",
  "impact": "보조 네임서버의 영역 전송이 중단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/named.conf",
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
      "platform": "Debian/Ubuntu",
      "command_template": [
        "sudoedit",
        "/etc/bind/named.conf.local"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/bind/named.conf.local"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux",
      "command_template": [
        "sudoedit",
        "/etc/named.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/named.conf"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
