#!/usr/bin/env bash
CODE=U-42
TITLE='불필요한 RPC 서비스 비활성화'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "rpcinfo와 활성 소켓을 확인하여 점검에 잡힌 불필요한 RPC 서비스를 식별하세요. NFS 등 의존 서비스를 확인하고 미사용 서비스의 유닛과 소켓 또는 inetd 항목을 중지하세요. 변경 전 활성 여부와 부팅 시 시작 여부를 각각 기록하고, 복구할 때 두 상태를 개별적으로 되돌리세요.",
  "impact": "RPC에 의존하는 NFS와 기타 서비스가 중단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "unit",
      "format": "systemd 유닛명",
      "description": "점검에서 발견한 미사용 서비스",
      "example": "rpcbind.socket",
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
