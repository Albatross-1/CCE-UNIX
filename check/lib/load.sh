# 점검 원본은 라이브러리를 불러오고, 빌드는 같은 순서로 내용을 출력한다.
cce_load_libraries() {
    local action=$1 directory=${BASH_SOURCE[0]%/*} name path
    shift
    for name; do
        case $name in
            result) path=$directory/../cce_result.sh ;;
            linux|config|net|ip|modes|ftp|snmp) path=$directory/$name.sh ;;
            *)
                printf '알 수 없는 CCE 라이브러리: %s\n' "$name" >&2
                return 2
                ;;
        esac
        "$action" "$path" || return 2
    done
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    cce_load_libraries cat "$@"
else
    cce_load_libraries source "$@"
fi
