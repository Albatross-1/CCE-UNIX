cce_facts=()
cce_result_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || return

cce_normalize_result() {
    case "${1,,}" in
        pass|met) printf '%s\n' pass ;;
        *) printf '%s\n' fail ;;
    esac
}

cce_fact() {
    (( $# == 5 )) || return 2
    cce_facts+=("$1" "$2" "$3" "$4" "$(cce_normalize_result "$5")")
}

cce_finish() {
    local filename=${0##*/}
    LC_ALL=C.UTF-8 python3 -I "$cce_result_dir/cce_result.py" "${filename%.sh}" \
        "$(cce_normalize_result "$1")" "$2" "$3" "${cce_facts[@]}"
}
