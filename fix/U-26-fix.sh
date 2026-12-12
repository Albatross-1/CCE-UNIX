#!/usr/bin/env bash
CODE=U-26
TITLE='/dev에 존재하는 일반 파일 점검'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "/dev에서 발견된 일반 파일이 장치 노드 대용이나 패키지·udev 관리 파일로 쓰이는지 확인하세요. 불필요하다고 확인된 파일을 격리하세요.",
  "impact": "장치 초기화나 파일을 참조하는 서비스에 영향이 있을 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/example.conf",
      "required": true
    },
    {
      "name": "quarantine",
      "format": "절대 경로",
      "description": "관리자만 접근하는 보관 디렉터리 안의 사용되지 않은 경로",
      "example": "/root/cce-quarantine/item",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "mv",
    "-T",
    "--no-clobber",
    "--",
    "<path>",
    "<quarantine>"
  ],
  "rollback_command": [
    "sudo",
    "mv",
    "-T",
    "--no-clobber",
    "--",
    "<quarantine>",
    "<path>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
