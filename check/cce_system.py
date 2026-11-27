"""Sudoers permissions, patch policy, time synchronization and log permissions."""

from datetime import date
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import stat

from cce_common import Unverified, loopback, read_text, require_root, run, split_config


def file_permissions(metadata, maximum):
    mode = stat.S_IMODE(metadata.st_mode)
    return metadata.st_uid == 0 and not (mode & ~maximum)


def describe_permissions(metadata):
    return "uid={}, 권한={:04o}".format(metadata.st_uid, stat.S_IMODE(metadata.st_mode))


def sudoers(audit, _args):
    path = Path("/etc/sudoers")
    expected = "일반 파일, UID 0, 권한 0640 이하"
    try:
        metadata = path.lstat()
    except FileNotFoundError:
        inactive = shutil.which("sudo") is None and not Path("/usr/bin/sudo").exists()
        audit.record("sudoers.permissions", path, expected, "sudo 미설치" if inactive else "sudoers 파일 없음", inactive)
        return
    passed = stat.S_ISREG(metadata.st_mode) and file_permissions(metadata, 0o640)
    observed = describe_permissions(metadata) if stat.S_ISREG(metadata.st_mode) else "일반 파일 아님"
    audit.record("sudoers.permissions", path, expected, observed, passed)


def os_release():
    path = "/etc/os-release"
    content = read_text(path, optional=True)
    if content is None:
        path = "/usr/lib/os-release"
        content = read_text(path)
    values = {}
    for line in content.splitlines():
        key, separator, value = line.partition("=")
        if separator and key in {"ID", "VERSION_ID"}:
            words = split_config(value, path)
            if len(words) == 1:
                values[key] = words[0]
    if not values.get("ID") or not values.get("VERSION_ID"):
        raise Unverified(path, "배포판 ID와 버전 정보를 확인하지 못했습니다.")
    return path, values["ID"], values["VERSION_ID"]


def read_patch_policy(path):
    try:
        policy = json.loads(read_text(path))
        for key in ("os_id", "os_version", "kernel_release", "policy_reference"):
            if not isinstance(policy[key], str) or not policy[key].strip():
                raise ValueError(key)
        for key in ("supported_until", "last_review"):
            policy[key] = date(*map(int, re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", policy[key]).groups()))
        if type(policy["review_interval_days"]) is not int or policy["review_interval_days"] < 1:
            raise ValueError("review_interval_days")
        if type(policy["vendor_advisories_applied"]) is not bool:
            raise ValueError("vendor_advisories_applied")
    except (AttributeError, KeyError, TypeError, ValueError) as error:
        raise Unverified(path, "패치 정책 근거 JSON의 필수 값 또는 날짜 형식이 올바르지 않습니다.", "invalid_patch_policy") from error
    return policy


def patch_management(audit, args):
    path, os_id, version = os_release()
    kernel = os.uname().release
    if not args.policy:
        audit.record("patch.os", path, "배포판 ID와 버전 확인", "{} {}".format(os_id, version), True)
        audit.record("patch.kernel", "uname -r", "실행 중인 커널 확인", kernel, True)
        raise Unverified("--policy", "패치 주기, 지원 종료일과 벤더 권고사항 검토·적용 기록이 필요합니다.", "patch_policy_review_required")

    policy = read_patch_policy(args.policy)
    today = date.today()
    age = (today - policy["last_review"]).days
    matches_os = (os_id, version) == (policy["os_id"], policy["os_version"])
    audit.record("patch.os", path, "{} {}".format(policy["os_id"], policy["os_version"]), "{} {}".format(os_id, version), matches_os)
    audit.record("patch.kernel", "uname -r", policy["kernel_release"], kernel, kernel == policy["kernel_release"])
    audit.record("patch.support", args.policy, "벤더 지원 기간 내", "지원 종료일 {}".format(policy["supported_until"]), today <= policy["supported_until"])
    audit.record("patch.interval", args.policy, "승인된 주기 {}일 이내 검토".format(policy["review_interval_days"]),
                 "최근 검토일 {}".format(policy["last_review"]), 0 <= age <= policy["review_interval_days"])
    applied = policy["vendor_advisories_applied"]
    audit.record("patch.advisories", args.policy, "검토한 벤더 보안 권고사항 적용", "적용 기록 확인" if applied else "미적용 기록", applied)


def active_time_services():
    services = run("systemctl", "list-units", "--type=service", "--state=active", "--plain", "--no-legend", "--no-pager", "--full").stdout
    commands = {
        "chronyd.service": "chrony", "chrony.service": "chrony",
        "ntpd.service": "ntpd", "ntp.service": "ntpd", "ntpsec.service": "ntpd",
        "systemd-timesyncd.service": "timesyncd",
    }
    return {commands[parts[0]] for parts in map(str.split, services.splitlines()) if parts and parts[0] in commands}


def usable_peer(address):
    try:
        peer = ipaddress.ip_address(address.split("%", 1)[0])
        return not (loopback(address) or peer.is_unspecified or peer.is_multicast)
    except ValueError:
        return False


def chrony_source():
    sources = run("chronyc", "-n", "sources").stdout
    tracking = run("chronyc", "-n", "tracking").stdout
    if not re.search(r"(?m)^Leap status\s*:\s*(?:Normal|Insert second|Delete second)\s*$", tracking):
        return "", ""
    match = re.search(r"(?m)^[\^=]\*\s+(\S+)", sources)
    return (match[1], "") if match else ("", "")


def ntpd_source():
    peers = run("ntpq", "-pn").stdout
    for line in peers.splitlines():
        if line.startswith("*") and len(line.split()) >= 7:
            address, _reference, stratum, peer_type, _when, _poll, reach, *_ = line.split()
            if stratum.isdecimal() and 0 < int(stratum) < 16 and peer_type in {"u", "s", "b", "B", "M"} and re.fullmatch(r"[0-7]+", reach) and int(reach, 8) > 0:
                return address[1:], ""
    return "", ""


def timesyncd_source():
    if run("timedatectl", "show", "--property=NTPSynchronized", "--value").stdout.strip() != "yes":
        return "", ""
    output = run("timedatectl", "show-timesync", "--property=ServerName", "--property=ServerAddress").stdout
    values = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
    return values.get("ServerAddress", ""), values.get("ServerName", "")


def approved_peer(address, name, approved):
    for value in approved:
        try:
            if ipaddress.ip_address(address) == ipaddress.ip_address(value):
                return True
        except ValueError:
            if name and name.rstrip(".").casefold() == value.rstrip(".").casefold():
                return True
    return False


def time_sync(audit, args):
    services = active_time_services()
    if len(services) != 1:
        audit.record("ntp.service", "systemctl", "활성 시각 동기화 서비스 1개", ", ".join(sorted(services)) or "활성 서비스 없음", False)
        return
    service = next(iter(services))
    address, name = {"chrony": chrony_source, "ntpd": ntpd_source, "timesyncd": timesyncd_source}[service]()
    synchronized = usable_peer(address)
    audit.record("ntp.source", service, "실제 동기화 중인 NTP 서버 또는 피어", address if synchronized else "동기화된 네트워크 피어 없음", synchronized)
    if not synchronized:
        return
    if not args.approved_source:
        raise Unverified("--approved-source", "동기화된 피어가 승인된 NTP 서버인지 확인할 목록이 필요합니다.", "ntp_approval_required")
    if service == "chrony" and not approved_peer(address, name, args.approved_source):
        try:
            name = run("chronyc", "-n", "sourcename", address).stdout.strip()
        except Unverified:
            name = ""
    approved = approved_peer(address, name, args.approved_source)
    audit.record("ntp.approval", "--approved-source", "승인 목록에 등록된 NTP 피어", "승인 목록 일치" if approved else "승인 목록에서 확인 불가", approved)


def log_permissions(audit, _args):
    require_root()
    directory = Path("/var/log")
    expected = "UID 0, 권한 0644 이하"
    if not directory.is_dir():
        raise Unverified(directory, "로컬 로그 디렉터리를 확인하지 못했습니다.")
    unreadable = []

    def walk_error(error):
        if not isinstance(error, FileNotFoundError):
            unreadable.append(error.filename or str(directory))

    count = 0
    violations = 0
    for root, dirs, files in os.walk(str(directory), onerror=walk_error):
        dirs.sort()
        for name in dirs:
            path = Path(root) / name
            if path.is_symlink():
                try:
                    resolved = path.resolve(strict=True)
                    resolved.relative_to(directory.resolve())
                except (OSError, ValueError, RuntimeError):
                    unreadable.append(str(path))
        for name in sorted(files):
            path = Path(root) / name
            try:
                metadata = path.stat()
            except FileNotFoundError:
                if path.is_symlink():
                    unreadable.append(str(path))
                continue
            except OSError as error:
                walk_error(error)
                continue
            if not stat.S_ISREG(metadata.st_mode):
                continue
            count += 1
            if not file_permissions(metadata, 0o644):
                violations += 1
                if violations <= 20:
                    audit.record("log.file", path, expected, describe_permissions(metadata), False)
    audit.record("log.permissions", directory, expected, "{}개 점검, {}개 기준 미충족".format(count, violations), violations == 0)
    for source in unreadable[:20]:
        audit.unverified("log.access", Unverified(source, "파일 속성 또는 링크 대상의 전체 범위를 확인하지 못했습니다."))
