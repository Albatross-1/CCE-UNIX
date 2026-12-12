#!/usr/bin/env bash
CODE=U-65
TITLE='NTP 및 시각 동기화 설정'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 시각 동기화 서비스가 하나만 남도록 정리하고 승인된 NTP 서버를 지정하세요. 다른 유닛의 변경 전 상태도 기록하세요. 설정 반영 후 실제 네트워크 피어와 점검의 --approved-source 인자가 일치하는지 확인하세요.",
  "impact": "동기화 원본과 보정 동작이 바뀌어 시간 의존 서비스에 영향이 있을 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/chrony.conf",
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
      "platform": "Debian/Ubuntu (chrony)",
      "command_template": [
        "sudoedit",
        "/etc/chrony/chrony.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/chrony/chrony.conf"
      ]
    },
    {
      "platform": "Debian/Ubuntu (systemd-timesyncd)",
      "command_template": [
        "sudoedit",
        "/etc/systemd/timesyncd.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/systemd/timesyncd.conf"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux (chrony)",
      "command_template": [
        "sudoedit",
        "/etc/chrony.conf"
      ],
      "rollback_command": [
        "sudo",
        "cp",
        "-a",
        "--",
        "<backup>",
        "/etc/chrony.conf"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
