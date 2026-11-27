#!/usr/bin/env bash
# Refresh the shared code inside each file transferred by ansible.builtin.script.
set -euo pipefail

check_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
check_only=false
case $#:${1-} in
    0:) ;;
    1:--check) check_only=true ;;
    *) printf 'Usage: %s [--check]\n' "${0##*/}" >&2; exit 2 ;;
esac

embed_libraries() {
    local script=$1 line names library
    local embedded=false skipping=false
    local -a libraries
    while IFS= read -r line || [[ -n $line ]]; do
        case $line in
            '# BEGIN CCE LIBS: '*)
                [[ $embedded == false ]] || return 1
                embedded=true
                skipping=true
                printf '%s\n' "$line"
                names=${line#'# BEGIN CCE LIBS: '}
                read -ra libraries <<< "$names"
                for library in "${libraries[@]}"; do
                    printf '\n# %s\n' "$library"
                    case $library in
                        result) cat -- "$check_dir/cce_result.sh" || return 1 ;;
                        linux|config|net|ip|modes|ftp|snmp) cat -- "$check_dir/lib/$library.sh" || return 1 ;;
                        *) return 1 ;;
                    esac
                done
                printf '\n'
                ;;
            '# END CCE LIBS')
                [[ $skipping == true ]] || return 1
                skipping=false
                printf '%s\n' "$line"
                ;;
            *)
                if [[ $skipping == false ]]; then printf '%s\n' "$line"; fi
                ;;
        esac
    done < "$script"
    [[ $embedded == true && $skipping == false ]]
}

temporary=
trap 'if [[ -n $temporary ]]; then unlink -- "$temporary"; fi' EXIT
for script in "$check_dir"/U-{53..67}.sh; do
    temporary=$(mktemp "${script}.XXXXXX")
    embed_libraries "$script" > "$temporary"
    bash -n "$temporary"
    if cmp -s -- "$script" "$temporary"; then
        unlink -- "$temporary"
    elif [[ $check_only == true ]]; then
        printf '%s has stale embedded libraries\n' "${script##*/}" >&2
        exit 1
    else
        chmod --reference="$script" "$temporary"
        mv -- "$temporary" "$script"
    fi
    temporary=
done
