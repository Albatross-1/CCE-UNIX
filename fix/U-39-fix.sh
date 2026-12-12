#!/usr/bin/env bash
CODE=U-39
TITLE='불필요한 NFS 서비스 비활성화'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "내보내기와 클라이언트 마운트, RPC 의존 관계를 확인하고 미사용 NFS 서버 유닛만 중지하세요. 운영상 필요하면 승인 근거를 기록하세요. 변경 전 활성 여부와 부팅 시 시작 여부를 각각 기록하고, 복구할 때 두 상태를 개별적으로 되돌리세요.",
  "impact": "연결된 NFS 클라이언트의 파일 접근이 중단됩니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "unit",
      "format": "systemd 유닛명",
      "description": "점검에서 발견한 미사용 서비스",
      "example": "nfs-server.service",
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
  ],
  "platform_commands": [
    {
      "platform": "Debian/Ubuntu",
      "command_template": [
        "sudo",
        "systemctl",
        "disable",
        "--now",
        "nfs-kernel-server.service"
      ],
      "rollback_command": [
        "sudo",
        "systemctl",
        "<restore-action>",
        "nfs-kernel-server.service"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux",
      "command_template": [
        "sudo",
        "systemctl",
        "disable",
        "--now",
        "nfs-server.service"
      ],
      "rollback_command": [
        "sudo",
        "systemctl",
        "<restore-action>",
        "nfs-server.service"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
