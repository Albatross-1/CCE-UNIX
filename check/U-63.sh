#!/usr/bin/env bash
# KISA U-63 sudo 명령어 접근 관리
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-63' "$@"
