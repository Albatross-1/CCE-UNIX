# Backend operations shared by U-02 and U-03.
PAM_BACKEND=
PAM_NAMES=()
PAM_CONTENTS=()

pam_is_debian() { grep -Eq '^ID=(ubuntu|debian)$' /etc/os-release; }

pam_require_module() {
    local file
    for file in /lib{,64}/security/"$1".so /usr/lib{,64}/security/"$1".so /usr/lib/*-linux-gnu/security/"$1".so; do
        [[ ! -f $file ]] || return 0
    done
    die "필수 PAM 모듈이 없습니다: $1"
}

pam_profile() {
    local name=$1 priority=$2 type=$3 stack=$4
    shift 4
    local path=/usr/share/pam-configs/$name content line
    [[ ! -e $path && ! -L $path ]] || die "기존 PAM 프로필을 확인하세요: $name"
    printf -v content 'Name: %s\nDefault: no\nPriority: %s\n%s-Type: %s\n%s:\n' \
        "$name" "$priority" "$stack" "$type" "$stack"
    for line; do content+=$'\t'"$line"$'\n'; done
    PAM_NAMES+=("$name")
    PAM_CONTENTS+=("$content")
    CHANGES+=("pam-auth-update: $name 활성화")
}

pam_backup_debian() {
    local name
    (( ${#PAM_NAMES[@]} )) || return 0
    for name in common-auth common-account common-password common-session common-session-noninteractive; do
        backup_file "$ETC/pam.d/$name"
    done
    for name in "${PAM_NAMES[@]}"; do backup_file "/usr/share/pam-configs/$name"; done
    printf '%s\n' "${PAM_NAMES[@]}" > "$BACKUP/pam-profiles"
}

pam_apply_debian() {
    local i path
    (( ${#PAM_NAMES[@]} )) || return 0
    for i in "${!PAM_NAMES[@]}"; do
        path=/usr/share/pam-configs/${PAM_NAMES[i]}
        make_temp "$path.XXXXXX"
        printf '%s' "${PAM_CONTENTS[i]}" > "$REPLY"
        chmod 0644 "$REPLY"
        replace_file "$REPLY" "$path"
    done
    DEBIAN_FRONTEND=noninteractive pam-auth-update --enable "${PAM_NAMES[@]}"
}

# Write a pwhistory rule before the token consumer, keeping all other rules.
pam_history_stack() {
    awk '
        /^[[:space:]]*-?password[[:space:]]/ && /^[^#]*pam_pwhistory\.so/ { next }
        /^[[:space:]]*-?password[[:space:]]+(required|requisite)[[:space:]]+pam_pwquality\.so/ { quality=1 }
        /^[[:space:]]*-?password[[:space:]].*pam_unix\.so.*use_authtok/ {
            if (!quality || inserted) exit 3
            print "password required pam_pwhistory.so use_authtok enforce_for_root remember=4"
            inserted=1
        }
        { print }
        END { if (!inserted) exit 3 }' "$1"
}

pam_write_history() {
    local path=$1
    make_temp "$path.cce.XXXXXX"
    cp --preserve=all "$path" "$REPLY"
    pam_history_stack "$path" > "$REPLY" || die "암호 이력 삽입 순서를 확인하세요: $path"
    replace_file "$REPLY" "$path"
}
