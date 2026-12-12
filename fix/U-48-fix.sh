#!/usr/bin/env bash
CODE=U-48
TITLE='expn, vrfy 명령어 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "Postfix는 disable_vrfy_command=yes로 설정하세요. Sendmail은 PrivacyOptions에 noexpn·novrfy 또는 goaway를 지정하세요. 설정 검사 및 반영 후 해당 SMTP 명령의 거부를 확인하고, 복구 때도 설정을 다시 반영하세요.",
  "impact": "메일 주소나 목록 확인을 위해 SMTP 명령을 사용하는 연동에 영향이 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/postfix/main.cf",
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
