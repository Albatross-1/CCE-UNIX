#!/usr/bin/env bash
# KISA U-58 불필요한 SNMP 서비스 구동 점검
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-58' "$@"
