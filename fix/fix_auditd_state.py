"""Capture and restore auditd state, including hosts without auditctl."""

import base64
import hashlib
import json
import os
import re
import socket
import stat
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from fix_state import save

AUDIT_GET = 1000
AUDIT_SET = 1001
AUDIT_ADD_RULE = 1011
AUDIT_DEL_RULE = 1012
AUDIT_LIST_RULES = 1013


def command(*args):
    return subprocess.check_output(args, universal_newlines=True, env={**os.environ, "LC_ALL": "C"})


def execute(*args, **kwargs):
    subprocess.run(args, check=True, stdin=subprocess.DEVNULL, stdout=sys.stderr, **kwargs)


def netlink(message, payload=b"", dump=False, ack=False):
    flags = 1 | (0x300 if dump else 0) | (4 if ack else 0)
    with socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, 9) as stream:
        stream.bind((0, 0))
        stream.settimeout(10)
        stream.sendto(struct.pack("=IHHII", 16 + len(payload), message, flags, 1, 0) + payload, (0, 0))
        while True:
            packet, _, packet_flags, sender = stream.recvmsg(65536)
            if sender[0] != 0 or packet_flags & socket.MSG_TRUNC:
                raise ValueError("커널 감사 응답을 읽지 못했습니다.")
            offset = 0
            while offset < len(packet):
                length, kind, reply_flags, sequence, _ = struct.unpack_from("=IHHII", packet, offset)
                if length < 16 or offset + length > len(packet) or sequence != 1 or reply_flags & 0x10:
                    raise ValueError("커널 감사 응답이 불완전합니다.")
                data = packet[offset + 16:offset + length]
                offset += (length + 3) & ~3
                if kind == 2:
                    error, = struct.unpack_from("=i", data)
                    if error:
                        raise OSError(-error, os.strerror(-error))
                    if ack:
                        return
                    raise ValueError("예상하지 못한 커널 감사 응답입니다.")
                if kind == 3 and dump:
                    if data and struct.unpack_from("=i", data)[0]:
                        raise ValueError("커널 감사 규칙을 모두 읽지 못했습니다.")
                    return
                if kind != message:
                    raise ValueError("예상하지 못한 커널 감사 응답입니다.")
                yield data
                if not dump:
                    return


def kernel_state():
    # AUDIT_GET and AUDIT_LIST_RULES are also used by auditctl -s and -l.
    status = next(netlink(AUDIT_GET))
    _, enabled, failure, pid, rate_limit, backlog_limit = struct.unpack_from("=6I", status)
    # The feature bitmap is between backlog and backlog_wait_time.
    backlog_wait_time, = struct.unpack_from("=I", status, 36)
    if enabled not in (0, 1, 2) or failure not in (0, 1, 2):
        raise ValueError("지원하지 않는 커널 감사 상태입니다.")
    return {
        "enabled": enabled, "failure": failure, "daemon_present": bool(pid),
        "rate_limit": rate_limit, "backlog_limit": backlog_limit, "backlog_wait_time": backlog_wait_time,
        "rules": [base64.b64encode(rule).decode("ascii") for rule in netlink(AUDIT_LIST_RULES, dump=True)],
    }


def restore_kernel(before):
    current = kernel_state()
    if current == before:
        return
    if current["enabled"] == 2 or before["enabled"] == 2:
        raise ValueError("잠긴 커널 감사 상태를 복구할 수 없습니다.")
    if current["daemon_present"] != before["daemon_present"]:
        raise ValueError("감사 데몬 상태가 원래 상태와 다릅니다.")
    if current["rules"] != before["rules"]:
        for operation, rules in ((AUDIT_DEL_RULE, current["rules"]), (AUDIT_ADD_RULE, before["rules"])):
            for rule in rules:
                list(netlink(operation, base64.b64decode(rule, validate=True), ack=True))
    for bit, key, index in ((2, "failure", 2), (8, "rate_limit", 4), (16, "backlog_limit", 5),
                            (32, "backlog_wait_time", 9), (1, "enabled", 1)):
        if current[key] != before[key]:
            values = [0] * 10
            values[0], values[index] = bit, before[key]
            list(netlink(AUDIT_SET, struct.pack("=10I", *values), ack=True))


def inventory(backend):
    if backend == "apt":
        rows = command("dpkg-query", "-W", "-f=${Package}\t${Architecture}\t${Version}\t${db:Status-Abbrev}\n")
    else:
        rows = command("rpm", "-qa", "--qf", "%{NAME}\t%{ARCH}\t%{EPOCHNUM}:%{VERSION}-%{RELEASE}\tii \n")
    packages = {}
    for row in rows.splitlines():
        name, arch, version, status = row.split("\t")
        if status[1] == "n":
            continue
        packages.setdefault(name + ":" + arch, []).append([version, status])
    return {key: sorted(values) for key, values in packages.items()}


def config_state(path):
    records = {}
    def visit(entry):
        info = entry.lstat()
        mode = info.st_mode
        if stat.S_ISDIR(mode):
            contents = None
        elif stat.S_ISLNK(mode):
            contents = os.readlink(entry)
        elif stat.S_ISREG(mode):
            contents = hashlib.sha256(entry.read_bytes()).hexdigest()
        else:
            raise ValueError(f"지원하지 않는 감사 설정 파일입니다: {entry}")
        attributes = {key: os.getxattr(entry, key, follow_symlinks=False).hex()
                      for key in os.listxattr(entry, follow_symlinks=False)}
        records[str(entry.relative_to(path))] = [mode, info.st_uid, info.st_gid, contents, attributes]
        if stat.S_ISDIR(mode):
            for child in sorted(entry.iterdir()):
                visit(child)

    if path.is_symlink() or (path.exists() and not path.is_dir()):
        raise ValueError(f"감사 설정 디렉터리를 확인하세요: {path}")
    if path.exists():
        visit(path)
    return records


def restore_config(path, payload, baseline):
    if config_state(path) == baseline:
        return
    if config_state(payload) != baseline:
        raise ValueError("감사 설정 백업 사본이 바뀌었습니다.")
    with tempfile.TemporaryDirectory(dir=path.parent, prefix=".cce-audit-") as staging:
        staged = Path(staging) / "original"
        displaced = Path(staging) / "current"
        if baseline:
            execute("cp", "-a", "--", str(payload), str(staged))
        if path.exists():
            os.replace(path, displaced)
        if baseline:
            try:
                os.replace(staged, path)
            except OSError:
                if displaced.exists():
                    os.replace(displaced, path)
                raise


def snapshot(backend, path, unit):
    return {"unit": unit, "kernel": kernel_state(), "packages": inventory(backend),
            "config": config_state(path)}


def apt_plan():
    output = command("apt-get", "-s", "--no-remove", "install", "auditd")
    plan = []
    for line in output.splitlines():
        if line.startswith("Inst "):
            match = re.fullmatch(r"Inst (\S+) \((\S+) .* \[([a-zA-Z0-9-]+)\]\)", line)
            if not match:
                raise ValueError(f"기존 패키지를 변경하는 APT 계획입니다: {line}")
            name, version, arch = match.groups()
            plan.append((name.split(":")[0] + ":" + arch, version))
        elif line.startswith(("Remv ", "Purg ")):
            raise ValueError(f"기존 패키지를 제거하는 APT 계획입니다: {line}")
    if not any(key.startswith("auditd:") for key, _ in plan):
        raise ValueError("APT 설치 계획에 auditd가 없습니다.")
    configured = {line.split()[1].split(":")[0] for line in output.splitlines() if line.startswith("Conf ")}
    if configured - {key.split(":")[0] for key, _ in plan}:
        raise ValueError("APT 계획에 기존 패키지 설정 변경이 포함됐습니다.")
    return plan


def payload_identity(backend, path):
    if backend == "apt":
        rows = command("dpkg-deb", "-f", str(path), "Package", "Architecture", "Version")
        values = dict(line.split(": ", 1) for line in rows.splitlines())
        return values["Package"] + ":" + values["Architecture"], values["Version"]
    name, arch, version = command(
        "rpm", "-qp", "--qf", "%{NAME}\t%{ARCH}\t%{EPOCHNUM}:%{VERSION}-%{RELEASE}", str(path)
    ).strip().split("\t")
    return name + ":" + arch, version


def prepare_transaction(root, backend, manager, before):
    directory = root / "packages"
    directory.mkdir(mode=0o700)
    if backend == "apt":
        plan = apt_plan()
        for key, version in plan:
            name, arch = key.split(":")
            download = name if arch == "all" else key
            execute("apt-get", "download", download + "=" + version, cwd=str(directory))
        files = {payload_identity(backend, path): str(path) for path in directory.glob("*.deb")}
        if set(files) != set(plan):
            raise ValueError("다운로드한 DEB 패키지가 APT 계획과 다릅니다.")
        paths = [files[item] for item in plan]
    else:
        execute(manager, "-y", "--setopt=obsoletes=False", "install", "--downloadonly",
                "--downloaddir=" + str(directory), "audit")
        paths = [str(path) for path in sorted(directory.glob("*.rpm"))]
        plan = [payload_identity(backend, path) for path in paths]
        if not any(key.startswith("audit:") for key, _ in plan):
            raise ValueError("DNF 설치 계획에 audit 패키지가 없습니다.")
    existing_names = {key.split(":")[0] for key in before}
    names = [key.split(":")[0] for key, _ in plan]
    if existing_names.intersection(names) or len(names) != len(set(names)):
        raise ValueError("트랜잭션에 기존 패키지 또는 중복 패키지가 포함됐습니다.")
    if inventory(backend) != before:
        raise ValueError("설치 계획을 준비하는 동안 패키지 상태가 바뀌었습니다.")
    # Persist the resolved new packages before any package script can run.
    transaction = root / "auditd-transaction"
    transaction.mkdir(mode=0o700)
    save(transaction, {"packages": dict(plan)})
    if backend == "apt":
        execute("dpkg", "--install", *paths, env={**os.environ, "DEBIAN_FRONTEND": "noninteractive"})
    else:
        execute("rpm", "--test", "-i", *paths)
        execute("rpm", "-i", *paths)
    installed = {key: [[version, "ii "]] for key, version in plan}
    if inventory(backend) != {**before, **installed}:
        raise ValueError("설치 결과가 승인된 패키지 트랜잭션과 다릅니다.")


def remove_transaction(root, backend, before):
    transaction = root / "auditd-transaction" / "manifest.json"
    if not transaction.exists():
        return
    planned = json.loads(transaction.read_text())["packages"]
    current = inventory(backend)
    if any(current.get(key) != values for key, values in before.items()):
        raise ValueError("기존 패키지 상태가 바뀌어 새 패키지 제거를 중단했습니다.")
    removable = []
    for key, version in planned.items():
        if key not in current:
            continue
        if key in before or len(current[key]) != 1 or current[key][0][0] != version:
            raise ValueError(f"새로 설치한 패키지 버전을 확인할 수 없습니다: {key}")
        name, arch = key.split(":")
        removable.append((name if arch == "all" else key) if backend == "apt" else name + "." + arch)
    if removable:
        # Direct removal checks dependencies and cannot select unrelated packages.
        if backend == "apt":
            execute("dpkg", "--purge", *removable)
        else:
            execute("rpm", "--test", "-e", *removable)
            execute("rpm", "-e", *removable)


def main(action, backend, path, root, unit, manager):
    root, path = Path(root), Path(path)
    before_dir = root / "auditd-before"
    before_file = before_dir / "manifest.json"
    after_file = root / "auditd-after" / "manifest.json"
    if action == "before":
        baseline = snapshot(backend, path, unit)
        if baseline["kernel"]["enabled"] == 2:
            raise ValueError("커널 감사가 잠겨 있어 상태를 복구할 수 없습니다.")
        for entry in [path / "audit.rules", *sorted((path / "rules.d").glob("*.rules"))]:
            if entry.is_file() and re.search(r"(?m)^\s*-e\s+2(?:\s|$)", entry.read_text()):
                raise ValueError(f"커널 감사를 잠그는 규칙이 있습니다: {entry}")
        before_dir.mkdir(mode=0o700)
        if baseline["config"]:
            execute("cp", "-a", "--", str(path), str(before_dir / "config"))
            if config_state(before_dir / "config") != baseline["config"]:
                raise ValueError("감사 설정을 백업하는 동안 원본이 바뀌었습니다.")
        save(before_dir, baseline)
    elif action == "after":
        after_file.parent.mkdir(mode=0o700)
        save(after_file.parent, snapshot(backend, path, unit))
    elif action == "validate":
        if snapshot(backend, path, unit) != json.loads(after_file.read_text()):
            raise ValueError("적용 후 감사 상태가 바뀌어 복구를 중단했습니다.")
    else:
        baseline = json.loads(before_file.read_text())
        if action == "install":
            prepare_transaction(root, backend, manager, baseline["packages"])
        elif action == "kernel":
            restore_kernel(baseline["kernel"])
        elif action == "remove":
            remove_transaction(root, backend, baseline["packages"])
        elif action == "config":
            restore_config(path, before_dir / "config", baseline["config"])
        elif action == "verify":
            observed = snapshot(backend, path, unit)
            different = [key for key in baseline if baseline[key] != observed[key]]
            if different:
                raise ValueError("복구 후 적용 전과 다른 상태: " + ", ".join(different))
        else:
            raise ValueError("지원하지 않는 감사 상태 작업입니다.")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (OSError, ValueError, KeyError, StopIteration, struct.error, subprocess.CalledProcessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(3)
