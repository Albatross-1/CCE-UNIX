#!/usr/bin/env bash
CODE=U-35
TITLE='익명 공유 서비스 비활성화'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "활성 설정에서 vsftpd anonymous_enable=NO 또는 ProFTPD Anonymous 블록 제거, NFS 내보내기의 anonuid·anongid·all_squash·sec=none 제거, Samba guest ok 및 guest only 비활성화를 해당 서비스에 적용하세요. NFS는 exportfs -ra, 다른 서비스는 유효 설정을 검증한 뒤 반영하세요. 복구 후에도 같은 절차로 반영하세요.",
  "impact": "게스트 파일 전송·공유와 NFS 익명 ID 매핑이 중단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/samba/smb.conf",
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
      "platform": "Debian/Ubuntu (ProFTPD)",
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
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux (vsftpd)",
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
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
