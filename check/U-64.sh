#!/usr/bin/env bash
# KISA U-64 주기적 보안 패치 및 벤더 권고사항 적용
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-64' "$@"
