#!/usr/bin/env bash
# KISA U-59 안전한 SNMP 버전 사용
script_dir=$(dirname -- "${BASH_SOURCE[0]}") || exit 2
LC_ALL=C.UTF-8 exec python3 -EsB "$script_dir/cce_audit.py" 'U-59' "$@"
