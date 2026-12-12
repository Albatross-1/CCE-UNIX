#!/usr/bin/env bash
CODE=U-40
TITLE='NFS 접근 통제'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 /etc/exports와 exports.d 설정에서 승인된 클라이언트만 명시하고 전체 허용을 제거하세요. 설정 파일은 root 소유 및 0644 이하로 맞추고 exportfs -ra로 반영하세요. 복구 후에도 같은 명령으로 반영하세요.",
  "impact": "NFS 마운트나 내보낸 파일에 대한 접근 범위가 바뀝니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/exports",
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
