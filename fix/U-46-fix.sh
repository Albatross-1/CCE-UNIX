#!/usr/bin/env bash
CODE=U-46
TITLE='일반 사용자의 메일 서비스 실행 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "Postfix는 authorized_submit_users를 승인된 계정으로 제한하세요. Sendmail은 PrivacyOptions에 restrictqrun을 반영하세요. 설정 검사 후 반영하고, Sendmail은 배포판 방식으로 mc에서 cf를 다시 생성하세요. 복구 시에도 설정을 다시 반영하세요.",
  "impact": "일반 사용자의 메일 제출이나 큐 실행이 차단될 수 있습니다.",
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
