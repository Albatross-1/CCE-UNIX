#!/usr/bin/env bash
# KISA U-54 암호화되지 않는 FTP 서비스 비활성화
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-54' "$@"
