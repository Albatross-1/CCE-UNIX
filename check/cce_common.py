"""Read-only primitives for Linux checks U-54 through U-67."""

from collections import namedtuple
import glob
import ipaddress
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess

from cce_result import emit_result


class Unverified(Exception):
    def __init__(self, source, message, reason="manual_review_required"):
        super().__init__(message)
        self.source = str(source)
        self.reason = reason


class Audit:
    def __init__(self, code, title):
        self.code = code
        self.title = title
        self.facts = []
        self.failed = False
        self.unverified_reason = None

    def record(self, key, source, expected, observed, passed):
        self.facts.append((key, str(source), expected, str(observed), "pass" if passed else "fail"))
        if passed is False:
            self.failed = True
        elif passed is None and self.unverified_reason is None:
            self.unverified_reason = "manual_review_required"

    def unverified(self, key, error):
        if self.unverified_reason is None:
            self.unverified_reason = error.reason
        self.record(key, error.source, "점검 근거 확인", str(error), None)

    def finish(self):
        if self.failed:
            status, reason, summary = "fail", "criteria_not_met", "점검 기준 미충족"
        elif self.unverified_reason or not self.facts:
            status = "fail"
            reason = self.unverified_reason or "manual_review_required"
            summary = "판정에 필요한 근거를 확인하지 못했습니다."
        else:
            status, reason, summary = "pass", "criteria_met", "점검 기준 충족"
        emit_result(self.code, status, reason, "{} {}".format(self.title, summary), self.facts)
        return 1 if self.failed else 2 if status == "fail" else 0


def require_root():
    if os.geteuid() != 0:
        raise Unverified("EUID", "root 권한으로 실행해야 합니다.", "permission_required")


def run(*command, allowed=(0,), timeout=8):
    env = dict(os.environ, LC_ALL="C", SYSTEMD_COLORS="0")
    env["PATH"] = os.environ.get("PATH", os.defpath) + ":/usr/sbin:/sbin"
    source = Path(command[0]).name
    try:
        result = subprocess.run(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            encoding="utf-8", errors="replace", env=env, timeout=timeout,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise Unverified(source, "조회 명령을 실행할 수 없거나 시간이 초과됐습니다.", "command_unavailable") from error
    if result.returncode not in allowed:
        raise Unverified(source, "조회 명령이 종료 코드 {}를 반환했습니다.".format(result.returncode), "command_failed")
    return result


def read_text(path, optional=False):
    path = Path(path)
    try:
        if not stat.S_ISREG(path.stat().st_mode):
            raise Unverified(path, "일반 설정 파일이 아닙니다.")
        return path.read_text(encoding="utf-8")
    except FileNotFoundError:
        if optional and not path.is_symlink():
            return None
        raise Unverified(path, "파일이 없습니다.", "file_unavailable")
    except (OSError, UnicodeError, ValueError) as error:
        raise Unverified(path, "파일을 UTF-8 텍스트로 읽을 수 없습니다.", "file_unavailable") from error


def split_config(line, source):
    try:
        return shlex.split(line, comments=True)
    except ValueError as error:
        raise Unverified(source, "설정 줄의 인용 부호를 해석할 수 없습니다.") from error


def config_path(explicit, defaults):
    if explicit is not None:
        if not Path(explicit).is_absolute():
            raise Unverified("서비스 실행 인수", "설정 파일 경로를 확정할 수 없습니다.")
        return Path(explicit)
    existing = [Path(path) for path in defaults if Path(path).exists() or Path(path).is_symlink()]
    if not existing or len({path.resolve() for path in existing}) != 1:
        raise Unverified(", ".join(defaults), "사용 중인 설정 파일 경로를 확정할 수 없습니다.")
    return existing[0]


def include_paths(pattern, source, optional=False):
    if not Path(pattern).is_absolute():
        raise Unverified(source, "상대 경로 또는 동적 include는 수동 확인이 필요합니다.")
    paths = sorted(Path(path) for path in glob.glob(pattern))
    if not paths and not optional:
        raise Unverified(source, "포함할 설정 파일을 찾지 못했습니다.")
    return paths


def process_args(pid):
    path = Path("/proc") / str(pid) / "cmdline"
    try:
        data = path.read_bytes().rstrip(b"\0")
        if data:
            return data.decode("utf-8").split("\0")
    except (OSError, UnicodeError) as error:
        raise Unverified(path, "실행 중인 프로세스 인수를 읽을 수 없습니다.") from error
    raise Unverified(path, "실행 중인 프로세스 인수를 확인하지 못했습니다.")


def process_environment(pid, names):
    path = Path("/proc") / str(pid) / "environ"
    keys = {name.encode("ascii") for name in names}
    try:
        values = {}
        for entry in path.read_bytes().split(b"\0"):
            key, separator, value = entry.partition(b"=")
            if separator and key in keys:
                values[key.decode("ascii")] = value.decode("utf-8")
        return values
    except (OSError, UnicodeError) as error:
        raise Unverified(path, "실행 중인 프로세스의 설정 경로를 확인할 수 없습니다.") from error


def option_values(args, option):
    values = []
    for index, arg in enumerate(args):
        if arg == option:
            if index + 1 == len(args):
                raise Unverified("서비스 실행 인수", "설정 옵션의 값이 없습니다.")
            values.append(args[index + 1])
        elif arg.startswith(option) and len(option) == 2:
            values.append(arg[len(option):])
    return values


def loopback(address):
    try:
        ip = ipaddress.ip_address(address.split("%", 1)[0])
    except ValueError:
        return False
    mapped = getattr(ip, "ipv4_mapped", None)
    return (mapped or ip).is_loopback


def restricted_source(address):
    """Check a single IP, subnet, or fully qualified hostname for an allowlist."""
    try:
        network = ipaddress.ip_network(address, strict=False)
        return network.prefixlen > 0 and not network.network_address.is_unspecified
    except ValueError:
        return bool(re.fullmatch(r"(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]*[a-z][a-z0-9-]*\.?", address, re.I)) or address.lower() == "localhost"


Listener = namedtuple("Listener", "protocol address port processes")
ServiceState = namedtuple("ServiceState", "active enabled listeners")


class Network:
    """Map local sockets and systemd units to the services named in the guide."""

    def __init__(self, check_boot=False):
        require_root()
        sockets = run("ss", "-H", "-lnutp").stdout
        self.listeners = []
        for line in sockets.splitlines():
            fields = line.split(None, 6)
            if len(fields) < 6 or ":" not in fields[4]:
                raise Unverified("ss", "리스너 출력 형식을 해석할 수 없습니다.")
            address, port = fields[4].rsplit(":", 1)
            metadata = fields[6] if len(fields) > 6 else ""
            processes = tuple((name, int(pid)) for name, pid in re.findall(r'\("([^"]+)",pid=(\d+),', metadata))
            if port.isdecimal():
                self.listeners.append(Listener(fields[0], address.strip("[]"), int(port), processes))
        common = ("--type=service,socket", "--no-legend", "--no-pager", "--full")
        units = run("systemctl", "list-units", "--all", "--plain", *common).stdout
        self.active = [parts[0] for parts in map(str.split, units.splitlines())
                       if len(parts) >= 3 and parts[2] not in {"inactive", "failed"}]
        self.enabled = []
        if check_boot:
            unit_files = run("systemctl", "list-unit-files", *common).stdout
            self.enabled = [parts[0] for parts in map(str.split, unit_files.splitlines())
                            if len(parts) >= 2 and parts[1] not in {"disabled", "masked", "masked-runtime", "static", "alias", "indirect"}]

    def service(self, names, ports, protocols):
        name_pattern = re.compile(names)

        def matches_unit(unit):
            return name_pattern.fullmatch(unit.rsplit(".", 1)[0].split("@", 1)[0])

        active = [unit for unit in self.active if matches_unit(unit)]
        enabled = [unit for unit in self.enabled if matches_unit(unit)]
        listeners = [listener for listener in self.listeners if listener.protocol in protocols and (
            listener.port in ports or any(name_pattern.fullmatch(name) for name, _ in listener.processes)
        )]
        return ServiceState(active, enabled, listeners)
