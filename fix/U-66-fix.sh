#!/usr/bin/env bash
CODE=U-66
TITLE='정책에 따른 시스템 로깅 설정'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "기관의 시설·우선순위와 로그 목적지를 --policy JSON에 반영한 뒤 실제 설정을 맞추세요. journald는 영구 저장과 현재 부팅 기록을, rsyslog는 정책 규칙과 서비스 시작 후 실제 로컬 파일 기록 또는 원격 수신 기록을 확인하세요. 원격 전달 변경 전후에 수집이 되는지 검증하세요.",
  "impact": "로그 저장 공간, 보존과 중앙 수집 범위가 달라질 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/rsyslog.conf",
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
