#!/usr/bin/env bash
CODE=U-61
TITLE='SNMP 접근 제어'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 SNMP 설정의 출발지 범위와 인증 사용자를 점검하세요. community 방식이 남아 있으면 승인된 IP로 제한하고, v3는 필요한 사용자와 인증 수준 및 뷰만 허용하세요. 방화벽과 수집기에서 함께 검증하세요.",
  "impact": "승인되지 않은 SNMP 수집이 차단됩니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/snmp/snmpd.conf",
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
