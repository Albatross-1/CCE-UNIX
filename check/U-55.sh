#!/usr/bin/env bash
# KISA U-55 FTP 계정 Shell 제한
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-55' "$@"
