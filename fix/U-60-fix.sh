#!/usr/bin/env bash
CODE=U-60
TITLE='SNMP Community String 복잡성'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "public 및 private 등 기본 community를 제거하세요. 호환성 때문에 남기는 값은 문자·숫자 조합 10자 이상 또는 문자·숫자·특수문자 조합 8자 이상으로 교체하세요. 같은 복잡도 기준을 SNMPv3 인증 암호와 사용 중인 암호화 암호에도 적용하세요. 실제 값은 명령 인자나 작업 이력에 남기지 말고 수집기에서 함께 교체하세요.",
  "impact": "기존 community를 사용하는 수집기가 연결되지 않을 수 있습니다.",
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
