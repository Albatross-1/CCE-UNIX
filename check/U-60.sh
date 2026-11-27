#!/usr/bin/env bash
# KISA U-60 SNMP Community String 복잡성 설정
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-60' "$@"
