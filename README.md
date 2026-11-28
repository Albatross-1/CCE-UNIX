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
| U-41 | 불필요한 automountd 제거 | |
| U-42 | 불필요한 RPC 서비스 비활성화 | |
| U-43 | NIS, NIS+ 점검 | |
| U-44 | tftp, talk 서비스 비활성화 | |
| U-45 | 메일 서비스 버전 점검 | |
| U-46 | 일반 사용자의 메일 서비스 실행 방지 | |
| U-47 | 스팸 메일 릴레이 제한 | |
| U-48 | expn, vrfy 명령어 제한 | |
| U-49 | DNS 보안 버전 패치 | |
| U-50 | DNS Zone Transfer 설정 | |
| U-51 | DNS 서비스의 취약한 동적 업데이트 설정 금지 | |
| U-52 | Telnet 서비스 비활성화 | |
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
