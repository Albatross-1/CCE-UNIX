#!/usr/bin/env bash
# /fix/U-12-fix.sh
# U-12 조치: 10분(TMOUT=600초) 동안 아무것도 안 하면 자동 로그아웃 (csh 는 autologout=10)
#
# [방법] 기준에 안 맞는 줄은 지우지 않고 주석으로 바꾼 뒤, /etc/profile 끝에 새 설정을 넣음.
#        if 한 줄, && 같은 복잡한 문장에 TMOUT 이 있으면 바꾸지 않고 멈춤.
# [주의] 새로 로그인할 때부터 적용됨. 감시(모니터링) 전용 계정은 예외를 따로 검토해야함.
# [실행] sudo bash fix/U-12-fix.sh --dry-run
#        sudo bash fix/U-12-fix.sh

CODE=U-12
TITLE='세션 종료 시간 설정'
GOAL='TMOUT=600, export TMOUT'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/profile
CSH_LIST=${CSH_PATHS:-"/bin/csh /usr/bin/csh /bin/tcsh /usr/bin/tcsh"}
EDIT_FILES=()            # "종류:파일" (주석으로 바꿀 줄이 있는 파일)
ADD_VALUE=0 ADD_EXPORT=0 ADD_CSH=0

# 파일 안의 설정 줄 카운트: "PASS 줄 개수  FAIL 줄 개수  애매한 줄 개수"
scan() {   # 파일 sh|csh
    awk -v mode="$2" '
        { line=$0; if (mode=="sh") sub(/(^|[[:space:]])#.*/, "", line); else sub(/#.*/, "", line) }
        mode=="sh" && line ~ /(^|[;&|[:space:]])TMOUT=/ {
            if (line ~ /^[[:space:]]*((export|readonly|typeset|declare)([[:space:]]+-[a-zA-Z]+)*[[:space:]]+)?TMOUT=["\047]?[A-Za-z0-9_]*["\047]?[[:space:]]*(;[[:space:]]*(export|readonly)[[:space:]]+TMOUT[[:space:]]*)*;?[[:space:]]*$/) {
                v=line; sub(/.*TMOUT=["\047]?/, "", v); sub(/[^A-Za-z0-9_].*/, "", v)
                if (v ~ /^[0-9]+$/ && v+0>=1 && v+0<=600) g++; else b++
            } else c++ }
        mode=="csh" && line ~ /(^|[;[:space:]])set[[:space:]].*autologout[[:space:]]*=/ {
            if (line ~ /^[[:space:]]*set[[:space:]]+(-r[[:space:]]+)?autologout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/) {
                v=line; sub(/.*=[[:space:]]*/, "", v); if (v+0>=1 && v+0<=10) g++; else b++
            } else c++ }
        END { print g+0, b+0, c+0 }' "$1"
}
# export TMOUT 이 있는지
exports() {
    awk '{ sub(/(^|[[:space:]])#.*/, "") }
         /(^|[;[:space:]])(export|(declare|typeset)[[:space:]]+-[a-zA-Z]*x[a-zA-Z]*)[[:space:]]([^;]*[[:space:]])?TMOUT([=;[:space:]]|$)/ { f=1 } END { exit !f }' "$1"
}
# 기준에 안 맞는 줄을 ":"(아무것도 안 하는 명령) + 주석으로 바꾼 내용을 출력
# 줄을 안지워서 if 블록의 문법 안깨짐.
disable_lines() {   # 파일 sh|csh
    awk -v mode="$2" '
        { line=$0; sub(/(^|[[:space:]])#.*/, "", line); bad=0 }
        mode=="sh" && line ~ /(^|[;[:space:]])TMOUT=/ { v=line; sub(/.*TMOUT=["\047]?/, "", v); sub(/[^A-Za-z0-9_].*/, "", v)
            if (!(v ~ /^[0-9]+$/ && v+0>=1 && v+0<=600)) bad=1 }
        mode=="sh" && add && line ~ /^[[:space:]]*(readonly|(declare|typeset)[[:space:]]+-r[a-z]*)[[:space:]]+TMOUT[[:space:]]*;?[[:space:]]*$/ { bad=1 }
        mode=="csh" && line ~ /autologout[[:space:]]*=/ { v=line; sub(/.*=[[:space:]]*/, "", v); if (!(v+0>=1 && v+0<=10)) bad=1 }
        bad { match($0, /^[[:space:]]*/); ind=substr($0, 1, RLENGTH); rest=substr($0, RLENGTH+1)
              if (mode=="sh") print ind ": # U-12 변경 전: " rest; else print ind "# U-12 변경 전: " rest; next }
        { print }' add="$ADD_VALUE" "$1"
}

sh_files() {   # 모든 사용자에게 적용되는 설정 파일 중 있는 것
    local file
    for file in "$ETC/profile" "$ETC"/profile.d/*.sh "$ETC/bashrc" "$ETC/bash.bashrc"; do
        [[ ! -f $file ]] || printf '%s\n' "$file"
    done
}

fix_plan() {
    local file good_n bad_n complex_n good=0 csh=0 csh_good=0 exported=0
    [[ -f $ETC/profile ]] || die "$ETC/profile 없음"

    while IFS= read -r file; do
        read -r good_n bad_n complex_n <<< "$(scan "$file" sh)"
        (( complex_n == 0 )) || die "$file 의 TMOUT 문장이 복잡함: 직접 수정"
        good=$((good + good_n))
        if (( bad_n )); then
            EDIT_FILES+=("sh:$file"); CHANGES+=("$file: 기준 밖 TMOUT ${bad_n}줄 주석 처리")
            ! exports <(disable_lines "$file" sh) || exported=1
        else
            ! exports "$file" || exported=1
        fi
    done < <(sh_files)

    if (( good == 0 )); then
        ADD_VALUE=1 ADD_EXPORT=1
        CHANGES+=("$ETC/profile: TMOUT=600, export TMOUT 추가")
        # 값 없이 "readonly TMOUT" 만 있으면 새 값을 넣을 수 없어서 함께 주석 처리
        while IFS= read -r file; do
            grep -Eq '^[[:space:]]*(readonly|(declare|typeset)[[:space:]]+-r[a-z]*)[[:space:]]+TMOUT[[:space:]]*;?[[:space:]]*(#.*)?$' "$file" || continue
            [[ " ${EDIT_FILES[*]} " == *" sh:$file "* ]] || { EDIT_FILES+=("sh:$file"); CHANGES+=("$file: readonly TMOUT 줄 주석 처리"); }
        done < <(sh_files)
    elif (( ! exported )); then
        ADD_EXPORT=1; CHANGES+=("$ETC/profile: export TMOUT 추가")
    fi

    for file in $CSH_LIST; do [[ ! -x $file ]] || csh=1; done
    (( csh )) || return 0
    for file in "$ETC/csh.cshrc" "$ETC/csh.login" "$ETC"/profile.d/*.csh; do
        [[ -f $file ]] || continue
        read -r good_n bad_n complex_n <<< "$(scan "$file" csh)"
        (( complex_n == 0 )) || die "$file 의 autologout 문장이 복잡함: 직접 수정"
        csh_good=$((csh_good + good_n))
        if (( bad_n )); then EDIT_FILES+=("csh:$file"); CHANGES+=("$file: 기준 밖 autologout ${bad_n}줄 주석 처리"); fi
    done
    if (( csh_good == 0 )); then
        [[ -f $ETC/csh.cshrc ]] || die "csh 가 설치됐으나 $ETC/csh.cshrc 없음"
        ADD_CSH=1; CHANGES+=("$ETC/csh.cshrc: set autologout=10 추가")
    fi
}

# 새 내용(표준 입력)을 임시 파일에 쓰기. 권한은 원본과 같게. 경로는 REPLY
prepare() {
    make_temp "$1.u12.XXXXXX"
    cp --preserve=all "$1" "$REPLY"
    cat > "$REPLY"
}

fix_apply() {
    local entry file mode
    local -a files=()
    # (1) 바꿀 파일을 모두 먼저 백업
    for entry in "${EDIT_FILES[@]}"; do files+=("${entry#*:}"); done
    (( ! ADD_EXPORT )) || files+=("$ETC/profile")
    (( ! ADD_CSH )) || files+=("$ETC/csh.cshrc")
    while IFS= read -r file; do backup_file "$file"; done < <(printf '%s\n' "${files[@]}" | awk '!seen[$0]++')

    # (2) FAIL 줄 주석 처리
    for entry in "${EDIT_FILES[@]}"; do
        mode=${entry%%:*} file=${entry#*:}
        prepare "$file" < <(disable_lines "$file" "$mode")
        [[ $mode != sh ]] || sh -n "$REPLY" 2>/dev/null || bash -n "$REPLY" || die "$file 문법 검사 실패"
        replace_file "$REPLY" "$file"
    done
    # (3) 새 설정 추가
    if (( ADD_EXPORT )); then
        file=$ETC/profile
        prepare "$file" < <(cat "$file"; echo; echo '# U-12 세션 종료 시간'; (( ! ADD_VALUE )) || echo 'TMOUT=600'; echo 'export TMOUT')
        sh -n "$REPLY" || die "$file 문법 검사 실패"
        replace_file "$REPLY" "$file"
    fi
    if (( ADD_CSH )); then
        file=$ETC/csh.cshrc
        prepare "$file" < <(cat "$file"; echo; echo '# U-12 세션 종료 시간'; echo 'set autologout=10')
        replace_file "$REPLY" "$file"
    fi
}

fix_main "$@"
