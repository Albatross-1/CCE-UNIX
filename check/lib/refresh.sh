#!/usr/bin/env bash
set -euo pipefail

check_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
dist_dir=$check_dir/../dist
load_prefix='source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" '
load_suffix=' || exit 2'
check_only=false
case $#:${1-} in
    0:) ;;
    1:--check) check_only=true ;;
    *) printf '사용법: %s [--check]\n' "${0##*/}" >&2; exit 2 ;;
esac

# 원본의 라이브러리 호출 한 줄을 복사할 함수 본문으로 바꾼다.
bundle_check() {
    local script=$1 line bundled=false
    local -a libraries
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line != "$load_prefix"* ]]; then
            printf '%s\n' "$line"
            continue
        fi
        [[ $bundled == false && $line == *"$load_suffix" ]] || return 1
        line=${line#"$load_prefix"}
        read -r -a libraries <<< "${line%"$load_suffix"}"
        [[ ${libraries[0]-} == result ]] || return 1
        bash "$check_dir/lib/load.sh" "${libraries[@]}" || return 1
        bundled=true
    done < "$script"
    [[ $bundled == true ]]
}

if [[ $check_only == true ]]; then
    staging=$(mktemp -d)
else
    mkdir -p -- "$dist_dir"
    staging=$(mktemp -d "$dist_dir/.cce-build.XXXXXXXX")
fi
trap 'rm -r -- "$staging"' EXIT

for script in "$check_dir"/U-{53..67}.sh; do
    name=${script##*/}
    if ! bundle_check "$script" > "$staging/$name" || ! bash -n "$staging/$name"; then
        printf '%s 실행본을 생성하지 못했습니다.\n' "$name" >&2
        exit 1
    fi
    if [[ $check_only == true && -d $dist_dir ]] && ! cmp -s -- "$dist_dir/$name" "$staging/$name"; then
        printf 'dist/%s를 다시 생성하세요.\n' "$name" >&2
        exit 1
    fi
    chmod --reference="$script" "$staging/$name"
done

if [[ $check_only == false ]]; then
    mv -- "$staging"/U-{53..67}.sh "$dist_dir/"
fi
