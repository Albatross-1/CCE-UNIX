#!/usr/bin/env bash
CODE=U-15
TITLE='소유자 또는 그룹이 없는 파일 및 디렉터리'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "점검에서 보고한 미등록 UID 또는 GID를 파일 용도와 대조하세요. 유지할 파일은 업무상 승인된 계정과 그룹으로 지정하고 폐기 대상은 별도 격리하세요.",
  "impact": "파일 접근 주체와 서비스의 읽기·쓰기 권한이 달라질 수 있습니다.",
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
      "name": "owner-group",
      "format": "사용자:그룹",
      "description": "승인된 소유자와 그룹",
      "example": "app:app",
      "required": true
    },
    {
      "name": "original-ids",
      "format": "UID:GID",
      "description": "변경 전 stat으로 기록한 숫자 UID와 GID",
      "example": "1001:1001",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "chown",
    "--no-dereference",
    "--",
    "<owner-group>",
    "<path>"
  ],
  "rollback_command": [
    "sudo",
    "chown",
    "--no-dereference",
    "--",
    "<original-ids>",
    "<path>"
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
