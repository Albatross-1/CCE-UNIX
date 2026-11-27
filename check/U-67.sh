#!/usr/bin/env bash
# KISA U-67 로그 디렉터리 소유자 및 권한 설정
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-67' "$@"
