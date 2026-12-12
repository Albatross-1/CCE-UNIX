#!/usr/bin/env bash
CODE=U-59
TITLE='안전한 SNMP 버전 사용'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 snmpd 설정에서 SNMPv1/v2c community 접근을 제거하고 승인된 SNMPv3 사용자만 설정하세요. 수집기를 먼저 이전하고 에이전트 설정 반영 후 v3 연결을 확인하세요. 복구 후에도 같은 방법으로 반영하세요.",
  "impact": "v1/v2c를 사용하는 수집기의 모니터링이 중단됩니다.",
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
