#!/usr/bin/env bash
CODE=U-41
TITLE='불필요한 automountd 비활성화'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "자동 마운트 맵과 사용 중인 경로를 확인한 뒤 불필요한 autofs 또는 automount 유닛을 중지하세요. 변경 전 활성 여부와 부팅 시 시작 여부를 각각 기록하고, 복구할 때 두 상태를 개별적으로 되돌리세요.",
  "impact": "자동 마운트 경로 접근이 실패할 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "unit",
      "format": "systemd 유닛명",
      "description": "점검에서 발견한 미사용 서비스",
      "example": "autofs.service",
      "required": true
    },
    {
      "name": "restore-action",
      "format": "systemctl 동작",
      "description": "기존 상태에 따라 start 또는 stop, enable 또는 disable을 각각 실행",
      "example": "start",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "systemctl",
    "disable",
    "--now",
    "<unit>"
  ],
  "rollback_command": [
    "sudo",
    "systemctl",
    "<restore-action>",
    "<unit>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
