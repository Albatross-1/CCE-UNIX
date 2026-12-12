#!/usr/bin/env bash
CODE=U-63
TITLE='sudoers 파일 소유자 및 권한 설정'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "기존 관리자 세션을 유지하세요. /etc/sudoers가 일반 파일인지 확인하고 원본을 cp -a로 보관한 뒤 소유자 UID 0과 0640 이하 권한으로 맞추세요. visudo -c와 새 세션의 sudo 동작을 검증하세요.",
  "impact": "파일 소유권 또는 권한 오류로 sudo를 사용할 수 없게 될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "backup",
      "format": "절대 경로",
      "description": "변경 전에 cp -a로 보관한 원본 파일",
      "example": "/root/cce-backup/sudoers",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "install",
    "-o",
    "root",
    "-g",
    "root",
    "-m",
    "0440",
    "--",
    "<backup>",
    "/etc/sudoers"
  ],
  "rollback_command": [
    "sudo",
    "cp",
    "-a",
    "--",
    "<backup>",
    "/etc/sudoers"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
