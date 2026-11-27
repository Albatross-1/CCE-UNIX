"""Entry point for the Linux audit scripts."""

import argparse
import sys

from cce_common import Audit, Unverified
from cce_ftp import encrypted_ftp, ftp_shell, ftp_access, ftp_root_login
from cce_snmp import snmp_service, snmp_version, snmp_complexity, snmp_access
from cce_banner import login_warnings
from cce_system import sudoers, patch_management, time_sync, log_permissions
from cce_logging import system_logging


CHECKS = {
    "U-54": ("암호화되지 않는 FTP 서비스 비활성화", encrypted_ftp),
    "U-55": ("FTP 계정 Shell 제한", ftp_shell),
    "U-56": ("FTP 서비스 접근 제어 설정", ftp_access),
    "U-57": ("Ftpusers 파일 설정", ftp_root_login),
    "U-58": ("불필요한 SNMP 서비스 구동 점검", snmp_service),
    "U-59": ("안전한 SNMP 버전 사용", snmp_version),
    "U-60": ("SNMP Community String 복잡성 설정", snmp_complexity),
    "U-61": ("SNMP Access Control 설정", snmp_access),
    "U-62": ("로그인 시 경고 메시지 설정", login_warnings),
    "U-63": ("sudo 명령어 접근 관리", sudoers),
    "U-64": ("주기적 보안 패치 및 벤더 권고사항 적용", patch_management),
    "U-65": ("NTP 및 시각 동기화 설정", time_sync),
    "U-66": ("정책에 따른 시스템 로깅 설정", system_logging),
    "U-67": ("로그 디렉터리 소유자 및 권한 설정", log_permissions),
}


def main(argv):
    if not argv or argv[0] not in CHECKS:
        print("check/U-54.sh~check/U-67.sh 중 점검 항목을 실행하세요.", file=sys.stderr)
        return 2
    code = argv[0]
    title, check = CHECKS[code]
    parser = argparse.ArgumentParser(prog=code + ".sh", description=title)
    if code == "U-64":
        parser.add_argument("--policy", metavar="FILE", help="승인된 패치 검토 기록 JSON (README 참고)")
    elif code == "U-65":
        parser.add_argument("--approved-source", metavar="SOURCE", action="append",
                            help="승인된 NTP 피어 주소 또는 호스트명. 여러 번 지정 가능")
    elif code == "U-66":
        parser.add_argument("--policy", metavar="FILE", help="승인된 로깅 규칙 텍스트 파일 (README 참고)")
    options = parser.parse_args(argv[1:])
    audit = Audit(code, title)
    try:
        if sys.platform != "linux":
            raise Unverified("OS", "Linux 점검 환경이 필요합니다.", "unsupported_os")
        check(audit, options)
    except Unverified as error:
        audit.unverified("check", error)
    except (OSError, UnicodeError) as error:
        source = getattr(error, "filename", None) or "Linux"
        audit.unverified("check", Unverified(source, "필요한 파일 또는 시스템 정보를 읽지 못했습니다.", "system_data_unavailable"))
    return audit.finish()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
