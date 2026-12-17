# CCE-UNIX

2026년 한국인터넷진흥원 상세가이드의 Unix 서버 점검 항목입니다(8~11쪽). 작업을 맡으면 담당자 열에 이름을 적습니다.

| 코드 | 항목 | 담당자 |
| --- | --- | --- |
| U-01 | root 계정 원격 접속 제한 | 최진혁 |
| U-02 | 비밀번호 관리정책 설정 | 최진혁 |
| U-03 | 계정 잠금 임계값 설정 | 최진혁 |
| U-04 | 비밀번호 파일 보호 | 최진혁 |
| U-05 | root 이외의 UID가 ‘0’ 금지 | 최진혁 |
| U-06 | 사용자 계정 su 기능 제한 | 최진혁 |
| U-07 | 불필요한 계정 제거 | 최진혁 |
| U-08 | 관리자 그룹에 최소한의 계정 포함 | 최진혁 |
| U-09 | 계정이 존재하지 않는 GID 금지 | 최진혁 |
| U-10 | 동일한 UID 금지 | 최진혁 |
| U-11 | 사용자 Shell 점검 | 최진혁 |
| U-12 | 세션 종료 시간 설정 | 최진혁 |
| U-13 | 안전한 비밀번호 암호화 알고리즘 사용 | 최진혁 |
| U-14 | root 홈, 패스 디렉터리 권한 및 패스 설정 | 오재영 |
| U-15 | 파일 및 디렉터리 소유자 설정 | 오재영 |
| U-16 | /etc/passwd 파일 소유자 및 권한 설정 | 오재영 |
| U-17 | 시스템 시작 스크립트 권한 설정 | 오재영 |
| U-18 | /etc/shadow 파일 소유자 및 권한 설정 | 오재영 |
| U-19 | /etc/hosts 파일 소유자 및 권한 설정 | 오재영 |
| U-20 | /etc/(x)inetd.conf 파일 소유자 및 권한 설정 | 오재영 |
| U-21 | /etc/(r)syslog.conf 파일 소유자 및 권한 설정 | 오재영 |
| U-22 | /etc/services 파일 소유자 및 권한 설정 | 오재영 |
| U-23 | SUID, SGID, Sticky bit 설정 파일 점검 | 오재영 |
| U-24 | 사용자, 시스템 환경변수 파일 소유자 및 권한 설정 | 오재영 |
| U-25 | world writable 파일 점검 | 오재영 |
| U-26 | /dev에 존재하지 않는 device 파일 점검 | 오재영 |
| U-27 | $HOME/.rhosts, hosts.equiv 사용 금지 | |
| U-28 | 접속 IP 및 포트 제한 | |
| U-29 | hosts.lpd 파일 소유자 및 권한 설정 | |
| U-30 | UMASK 설정 관리 | |
| U-31 | 홈 디렉토리 소유자 및 권한 설정 | |
| U-32 | 홈 디렉토리로 지정한 디렉토리의 존재 관리 | |
| U-33 | 숨겨진 파일 및 디렉토리 검색 및 제거 | |
| U-34 | Finger 서비스 비활성화 | |
| U-35 | 공유 서비스에 대한 익명 접근 제한 설정 | |
| U-36 | r 계열 서비스 비활성화 | |
| U-37 | crontab 설정파일 권한 설정 미흡 | |
| U-38 | DoS 공격에 취약한 서비스 비활성화 | |
| U-39 | 불필요한 NFS 서비스 비활성화 | |
| U-40 | NFS 접근 통제 | 한경미 |
| U-41 | 불필요한 automountd 제거 | 한경미 |
| U-42 | 불필요한 RPC 서비스 비활성화 | 한경미 |
| U-43 | NIS, NIS+ 점검 | 한경미 |
| U-44 | tftp, talk 서비스 비활성화 | 한경미 |
| U-45 | 메일 서비스 버전 점검 | 한경미 |
| U-46 | 일반 사용자의 메일 서비스 실행 방지 | 한경미 |
| U-47 | 스팸 메일 릴레이 제한 | 한경미 |
| U-48 | expn, vrfy 명령어 제한 | 한경미 |
| U-49 | DNS 보안 버전 패치 | 한경미 |
| U-50 | DNS Zone Transfer 설정 | 한경미 |
| U-51 | DNS 서비스의 취약한 동적 업데이트 설정 금지 | 한경미 |
| U-52 | Telnet 서비스 비활성화| 한경미 |
| U-53 | FTP 서비스 정보 노출 제한 | 신창민 |
| U-54 | 암호화되지 않는 FTP 서비스 비활성화 | 신창민 |
| U-55 | FTP 계정 Shell 제한 | 신창민 |
| U-56 | FTP 서비스 접근 제어 설정 | 신창민 |
| U-57 | Ftpusers 파일 설정 | 신창민 |
| U-58 | 불필요한 SNMP 서비스 구동 점검 | 신창민 |
| U-59 | 안전한 SNMP 버전 사용 | 신창민 |
| U-60 | SNMP Community String 복잡성 설정 | 신창민 |
| U-61 | SNMP Access Control 설정 | 신창민 |
| U-62 | 로그인 시 경고 메시지 설정 | 신창민 |
| U-63 | sudo 명령어 접근 관리 | 신창민 |
| U-64 | 주기적 보안 패치 및 벤더 권고사항 적용 | 신창민 |
| U-65 | NTP 및 시각 동기화 설정 | 신창민 |
| U-66 | 정책에 따른 시스템 로깅 설정 | 신창민 |
| U-67 | 로그 디렉터리 소유자 및 권한 설정 | 신창민 |

## 결과 JSON의 추가 필드

- `verdict_reason`은 중복을 뺀 대상 이름을 최대 3개까지 적고 나머지는 “외 N개”로 줄입니다. 항목별 기준과 판정 이유 또는 직접 확인할 내용을 600자 이내로 설명합니다.
- `observations`는 대상, 현재값, 기준, 행의 의미를 각 200자 이내로 표시합니다. `ok`는 충족 시 `true`, 미충족 시 `false`, 수동 확인 시 `null`입니다. 판정에 쓰인 행(`decisive`)부터 생략 안내를 포함해 최대 30행을 표시합니다.
- `fix_snippet`은 U-01~03의 SSH·비밀번호·계정 잠금 정책과 U-16, U-18~22, U-29, U-37의 파일 소유자·권한 조치 예시입니다. 실행 줄 끝에는 현재값을 적고, 20줄을 넘으면 마지막 줄에 생략한 줄 수를 표시합니다. 한 줄에 최대 200자, 전체 20줄까지 표시하며 U-20은 접근 영향 경고만 제공합니다. 양호하거나 수집에 실패하면 `null`입니다. 점검은 명령을 실행하지 않습니다.

## 공통 함수 사용

점검 스크립트 상단에서 필요한 모듈을 불러옵니다. 아래는 계정과 파일 권한을 읽는 예입니다.

```bash
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" linux accounts config modes || exit 2
uid_min=$(cce_login_defs_number /etc/login.defs UID_MIN 1000)
metadata=$(cce_file_stat /etc/passwd) || exit 2
read -r uid gid mode <<< "$metadata"
```

| 모듈 | 함수와 인수 | 결과 |
| --- | --- | --- |
| `accounts` | `cce_login_defs_number FILE KEY DEFAULT` | 마지막 숫자 설정값을 출력합니다. 읽을 값이 없으면 `DEFAULT`를 사용합니다. |
| `accounts` | `cce_no_login_shell SHELL` | `/sbin/nologin` 등 로그인 대상에서 제외할 셸 경로면 0을 반환합니다. |
| `accounts` | `cce_nss_records DATABASE [KEY]` | `passwd` 또는 `group` 레코드를 출력합니다. 0은 성공, 1은 조회 오류, 2는 단일 키 미발견입니다. |
| `config` | `cce_config_word_values FILE KEY` | `allow 계정명`처럼 공백으로 구분된 설정에서 해당 키의 값을 줄별로 출력합니다. |
| `modes` | `cce_file_stat PATH [nofollow 또는 follow]` | 숫자 UID·GID와 8진수 권한을 출력합니다. 기본은 링크 자체이며 `follow`는 링크 대상을 조회합니다. |
| `modes` | `cce_mode_ok UID MODE MASK [EXPECTED_UID]` | 기대 UID와 일치하고 허용된 권한 비트만 있으면 0입니다. 기대 UID 기본값은 0입니다. |

`cce_nss_records`와 `cce_file_stat`을 쓸 때는 `linux`도 불러옵니다. Linux 서비스는 `result linux net`을 불러온 뒤 `cce_network boot`와 `cce_service NAMES PROTOCOLS PORTS`로 확인합니다. 세 인수에는 각각 서비스 이름, 프로토콜, 포트 정규식을 전달합니다.

## U-01~U-13 실행

```bash
sudo bash check/U-01.sh                  # 점검
sudo bash fix/U-01-fix.sh --dry-run      # 변경 예정 내용 확인 (변경 없음)
sudo bash fix/U-01-fix.sh --apply --accept-access-impact
sudo bash fix/U-01-fix.sh --rollback --backup-id "$backup_id"
```

### 점검 항목

| 항목 | 내용 | 양호 기준 |
|---|---|---|
| U-01 | root 계정 원격 접속 제한 | SSH `PermitRootLogin no`, Telnet 미사용 또는 root 접속 차단 |
| U-02 | 비밀번호 관리정책 설정 | 8자 이상, 대·소문자·숫자·특수문자 포함, 사용 기간 1~90일, 이전 비밀번호 4개 기억, root에도 적용 |
| U-03 | 계정 잠금 임계값 설정 | 잠금 횟수(`deny`) 1~10 |
| U-04 | 비밀번호 파일 보호 | shadow 사용, 비밀번호 암호화 또는 계정 잠금 |
| U-05 | root 이외의 UID 0 금지 | UID 0 계정은 root 하나 |
| U-06 | su 기능 제한 | `pam_wheel` 또는 su 파일 권한(예: 4750)으로 제한. 일반 계정이 없으면 양호 |
| U-07 | 불필요한 계정 제거 | 삭제 지정 계정이 없고, 확인이 필요한 미사용 계정이 없음 |
| U-08 | 관리자 그룹 최소 계정 | GID 0 그룹에 root, 기본 계정, 허용 계정만 포함 |
| U-09 | 계정 없는 그룹 제거 | 삭제 지정 그룹, 빈 일반 그룹, 존재하지 않는 GID를 쓰는 계정이 없음 |
| U-10 | 동일한 UID 금지 | 중복 UID 없음 |
| U-11 | 사용자 shell 점검 | 로그인이 불필요한 계정의 shell이 `nologin` 또는 `false` |
| U-12 | 세션 종료 시간 설정 | `TMOUT` 1~600초와 `export`, csh 설치 시 `autologout` 1~10분 |
| U-13 | 안전한 비밀번호 암호화 알고리즘 사용 | 저장된 해시, `login.defs`, PAM이 SHA-256, SHA-512 또는 yescrypt |

### 변경 사항

- 인자를 생략하거나 `--dry-run`을 지정하면 변경 계획을 확인합니다. 실제 조치는 `--apply`를 지정할 때만 실행합니다. U-01·03·06은 `--accept-access-impact`, U-18은 `--accept-shadow-group-impact`가 필요합니다.
- 적용 전에 `/var/backups/kisa/<항목>/<백업-ID>/`에 원본과 명세를 보관합니다. 백업 경로는 `--backup-root`로 지정할 수 있습니다. `--rollback --backup-id <백업-ID>`로 복구하며, 적용 이후 설정이 바뀌면 복구를 거부합니다.
- 적용 뒤 같은 항목의 `check/`를 실행합니다. JSON과 종료 코드를 함께 확인하며 재점검에 실패하면 백업으로 복구를 시도합니다. 복구 후에는 원래 판정이 다시 나타날 수 있습니다.
- stdout은 한 줄 JSON입니다. `contract_version: 2`와 `operation`, `outcome`, `backup_id`, `before`, `after`, `rollback`을 기록합니다. `--contract-version`은 버전 번호를 출력합니다.
- 각 조치 스크립트에서 `--describe`를 단독 실행하면 권한 상승 없이 모드, 설명, 영향, 입력값, 적용·롤백 명령 템플릿을 JSON으로 확인할 수 있습니다. 콘솔은 `manual` 항목을 운영자 검토 대상으로 표시하고, `requires_consent: true`이면 영향 설명을 보여 준 뒤 운영자가 확인한 경우에만 `consent_flag`를 포함해 적용합니다. 명령 템플릿은 인자 배열이며 `<이름>` 자리표시자를 실제 값으로 바꿉니다.
- `guide_only: true`인 항목은 수동 조치 안내를 제공합니다. `platform_commands`가 있으면 설치된 배포판과 서비스에 맞는 명령을 선택하세요. 운영자가 변경 전에 원본 파일이나 상태를 별도로 보관하고, 안내의 롤백 명령으로 복구합니다. 스크립트에 `--apply`를 지정하면 변경 없이 안내를 출력하고 종료 코드 2를 반환합니다.
- 종료 코드 `0`은 정상 완료, `1`은 재점검 미충족, `2`는 인자·동의·전제조건 거부, `3`은 실행 또는 복구 오류입니다. 변경 예정이 있는 미리보기도 정상 완료하면 `0`입니다.
- 실행에는 Bash와 Python 3가 필요합니다. `fix_common.sh`와 `fix_state.py`를 `fix/`에 함께 둡니다. 로그인 설정을 조치할 때는 별도의 관리자 세션을 열어 둡니다.

### 항목별 참고

- U-01 조치는 SSH 드롭인을 추가합니다. Telnet은 수동 조치가 필요하며, `Match` 블록에 `PermitRootLogin`이 있으면 중단합니다. 실행 전에 root가 아닌 관리자 계정의 접속을 확인합니다.
- U-02·03은 Debian·Ubuntu에서 `pam-auth-update`, 관리형 RPM 계열에서 `authselect`를 사용합니다. U-02 기본 적용과 `--config-only`는 PAM 정책과 신규 계정 기본값을 바꿉니다. 기존 계정의 사용 기간이나 비밀번호를 변경하려면 대화형 터미널에서 `--update-accounts`를 지정합니다. `--defer`는 다음 로그인 때 변경을 요청하는 기존 옵션입니다. U-03은 `deny`가 기준을 벗어나면 10으로 설정합니다. 잠긴 계정은 `sudo faillock --user 계정 --reset`으로 해제합니다.
- U-04 조치는 `pwconv`로 비밀번호를 shadow로 옮깁니다. 평문 또는 빈 비밀번호는 수동 조치가 필요합니다.
- U-05는 root 외 UID 0 계정에 `--account 이름:새UID`로 새 UID를 지정합니다. 자동 배정은 `--auto-uid`를 사용합니다. 파일 소유권은 바꾸지 않으므로 직접 검토합니다.
- U-06은 Debian·Ubuntu의 `sudo` 그룹과 RPM 계열의 `wheel` 그룹으로 `su`를 제한합니다. `--add-user 계정`으로 관리자를 추가할 수 있습니다. 현재 작업 중인 관리자가 적용 뒤 해당 그룹에 없으면 중단합니다.
- U-07~U-09는 필요에 따라 `check/U-07.conf`, `U-08.conf`, `U-09.conf`를 직접 작성합니다. 한 줄에 `allow 이름`(허용)을 적고, U-07과 U-09는 `remove 이름`(삭제 지정)도 사용할 수 있습니다. 파일은 자동 생성되지 않습니다.
- U-07 점검은 최근 90일 접속 기록을 기준으로 미사용 계정을 찾습니다. 조치를 옵션 없이 터미널에서 실행하면 확인할 계정을 하나씩 묻습니다(`y` 유지, `n` 삭제, `q` 종료). 선택은 저장하지 않습니다. `--user 계정`으로 지정할 수도 있으며, 홈 디렉터리는 삭제하지 않습니다.
- U-08 조치는 `--user 계정`으로 지정한 계정을 GID 0 그룹의 추가 구성원에서 제거합니다. 기본 그룹이 GID 0인 계정은 수동 조치가 필요합니다.
- U-09 조치는 `--group 그룹` 또는 설정 파일의 `remove` 그룹을 삭제합니다. 시스템 그룹, 계정이 있는 그룹, 소유 파일이 있는 그룹은 삭제하지 않습니다.
- U-10은 `--account 이름:새UID`로 선택한 중복 계정의 UID를 바꿉니다. 기존 `--user 계정`으로 자동 배정하려면 `--auto-uid`를 함께 지정합니다. 기존 UID를 유지할 계정이 하나 이상 남아야 하며, 파일 소유권은 직접 검토합니다.
- U-11 조치는 대상 시스템 계정의 shell을 `nologin` 등으로 바꿉니다. 로그인이 필요한 계정은 `--skip 계정`으로 제외합니다.
- U-12는 드롭인에 `TMOUT=600`과 `readonly`·`export`를 설정합니다. csh가 설치됐다면 시작 디렉터리에 `autologout=10` 드롭인을 추가합니다. 새 로그인부터 적용됩니다. 해석하기 어려운 복합 구문이 있으면 중단합니다.
- U-13 조치는 약한 설정을 SHA-512로 바꾸고, 약한 해시를 쓰는 계정마다 비밀번호 재설정 여부를 묻습니다. `--config-only`는 설정만 변경합니다. 잠긴 계정은 건드리지 않습니다. `authselect`가 관리하는 PAM 파일에 수정이 필요하면 중단합니다.

## 추가 조치

| 실행 파일 | 동작 |
|---|---|
| `fix/U-18-fix.sh` | RedHat 계열은 조치 정책을 기본으로 선택하고 Ubuntu·Debian 등은 점검만 합니다. 조치하려면 `--accept-shadow-group-impact`가 필요합니다. `--policy-json '{"shadow_policy":"inspect"}'`로 조치를 끌 수 있습니다. |
| `fix/U-37-fix.sh` | crontab·at와 cron.d의 소유자 및 권한을 확인합니다. Debian·Ubuntu에서 crontab 그룹을 사용하는 기존 실행 파일의 setgid 비트는 유지합니다. |
| `fix/U-62-fix.sh` | `/etc/issue`와 `/etc/issue.net`에 경고를 쓰고 SSH Banner를 지정합니다. `--policy-json '{"login_banner":"Authorized access only."}'`로 문구를 지정합니다. 재점검과 복구는 로컬·SSH 배너를 검사합니다. |
| `fix/auditd-fix.sh` | `linux.auditd.service` 항목을 실행합니다. 패키지·유닛 상태를 기록하고 서비스 가동을 확인합니다. 패키지 설치를 차단하려면 `--policy-json '{"install_package":false}'`를 지정합니다. |

`check/U-62.sh` 단독 실행은 기존 범위대로 다른 서비스의 배너도 검사합니다. auditd는 패키지가 없어도 커널 감사 설정과 규칙을 기록합니다. 롤백은 유닛과 커널 상태를 복원하고, 이번 APT·DNF 트랜잭션에 추가된 패키지만 제거한 뒤 감사 설정을 복구합니다. 적용 전 기록과 다르면 JSON의 `outcome`에 `rollback_incomplete`를 기록하고 종료 코드 `3`을 반환합니다.

## U-40~U-52 실행

U-40~U-52는 결과 출력과 Linux 서비스 조회에 check/lib/의 공통 함수를 사용합니다. 점검할 서버로 옮길 때 저장소의 디렉터리 구조를 유지한 뒤 실행합니다.

    sudo bash check/U-40.sh

## U-53~U-67 실행

U-53~U-67은 Ubuntu와 Rocky 등 systemd 기반 Linux에서 Bash 4.4 이상으로 실행합니다. 점검할 서버에 `CCE-UNIX/` 전체를 디렉터리 구조 그대로 옮긴 뒤, 해당 디렉터리에서 실행할 항목을 지정합니다. 각 점검 스크립트는 `check/lib/`의 공통 함수와 `check/cce_result.sh`의 JSON 출력 함수를 자동으로 불러옵니다.

```bash
sudo bash check/U-53.sh
```

점검 결과는 표준 출력에 JSON 한 줄로 기록됩니다. 보고서 필수 필드인 `code`, `scope`, `title`, `status`, `evidence`를 포함하며 `scope`는 `Linux`입니다. `status`와 근거 항목의 `result`는 `pass` 또는 `fail`입니다. U-54~U-67의 종료 코드 0은 기준 충족, 1은 기준 미충족, 2는 수동 확인 필요 또는 실행 오류입니다. 수동 확인 사유는 `reason_code`와 `evidence_items`에 기록됩니다.

- FTP 점검은 vsftpd와 ProFTPD의 리스너 및 설정을 확인합니다. 방화벽, 복합 가상 호스트, 레거시 데몬으로만 제어되는 정책은 수동 확인이 필요할 수 있습니다. SNMP 점검은 Net-SNMP 설정을 확인하며 기존 v3 키만으로 원본 암호의 복잡도를 확인할 수 없는 경우 수동 확인을 기록합니다.
- U-64는 `--policy FILE`로 원격 호스트에 있는 승인된 패치 검토 기록을 받으며, 이 JSON을 읽을 때 `jq`를 사용합니다. JSON의 문자열 필드는 `os_id`, `os_version`, `kernel_release`, `policy_reference`, `supported_until`, `last_review`입니다. 날짜는 `YYYY-MM-DD`, `review_interval_days`는 양의 정수, `vendor_advisories_applied`는 검토 후 적용 여부를 나타내는 불리언입니다. 벤더 지원 기간과 권고사항 적용 기록을 파일에 기입하면 스크립트가 실행 중인 OS·커널과 검토 주기를 대조합니다.
- U-65는 `--approved-source SOURCE`를 반복해 승인된 NTP 서버를 받습니다. 현재 선택된 피어와 대조할 수 있도록 IP 주소를 사용할 수 있습니다. Chrony와 systemd-timesyncd에서 구성된 원본 호스트명을 확인할 수 있는 경우 호스트명도 사용할 수 있습니다.
- U-66은 `--policy FILE`로 승인된 로깅 규칙을 받습니다. 파일에 `authpriv.* /var/log/secure`처럼 rsyslog selector와 목적지를 한 줄에 하나씩 입력합니다. `journal persistent` 행은 디스크 저널에 현재 부팅 기록이 있는지 확인합니다. 원격 수집기 수신과 복합 rsyslog ruleset은 수동 확인이 필요합니다.

### 추가 자동 조치

U-14·17·24·27·30·31·34·36·38·43·44·52·67은 기본 미리보기와 백업 ID 롤백을 지원합니다. `--describe`에서 변경 범위와 영향을 확인할 수 있습니다.

U-14·17·24·30·31·67은 파일 권한·소유자 또는 설정값만 바꿉니다. U-27·34·36·38·43·44·52는 레거시 접속을 차단하거나 서비스를 중지할 수 있어 `--accept-access-impact`가 필요합니다. U-36 동의에는 r 계열 서비스 미사용 확인이 포함됩니다. U-38은 NTP·DNS·SNMP를 변경하지 않으며 U-43의 NSS 참조만 발견된 판정은 수동 확인으로 유지합니다.

자동 조치는 점검으로 확인한 경로와 유닛, 단순 inetd·xinetd 설정을 대상으로 합니다. 공유 홈, 복합 셸 설정, 관리 유닛을 특정할 수 없는 리스너는 운영자가 검토합니다.
