"""Durable state and JSON validation for the CCE fix entry points."""

import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
from pathlib import Path


def save(root, data):
    with tempfile.NamedTemporaryFile(mode="w", dir=root, delete=False) as output:
        name = output.name
        json.dump(data, output, ensure_ascii=False)
        output.flush()
        os.fsync(output.fileno())
    os.replace(name, root / "manifest.json")


def fingerprint(path, metadata_only=False, allow_link=False):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if path.parent.resolve() != path.parent:
        raise ValueError(f"일반 상위 디렉터리가 필요합니다: {path}")
    if allow_link and stat.S_ISLNK(info.st_mode):
        return [info.st_dev, info.st_ino, info.st_uid, info.st_gid, stat.S_IMODE(info.st_mode),
                "link:" + os.readlink(path), {}]
    if metadata_only and stat.S_ISDIR(info.st_mode):
        return [info.st_dev, info.st_ino, info.st_uid, info.st_gid, stat.S_IMODE(info.st_mode),
                None, {key: os.getxattr(path, key).hex() for key in os.listxattr(path)}]
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError(f"일반 단일 링크 파일이 필요합니다: {path}")
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(65536), b""):
            digest.update(block)
    return [info.st_dev, info.st_ino, info.st_uid, info.st_gid, stat.S_IMODE(info.st_mode),
            digest.hexdigest(), {key: os.getxattr(path, key).hex() for key in os.listxattr(path)}]



def entry_fingerprint(path, entry):
    return fingerprint(path, entry["metadata_only"], entry.get("allow_link", False))

def private(path):
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o077 or path.resolve() != path:
        raise ValueError(f"root 전용 백업 디렉터리가 필요합니다: {path}")


def checked_result(code, rc, raw):
    value = json.loads(raw)
    if (value.get("schema_version") != 1 or value.get("code") != code
            or (rc, value.get("status")) not in {(0, "pass"), (1, "fail"), (2, "fail"), (2, "unknown")}):
        raise ValueError("점검 JSON과 종료 코드가 일치하지 않습니다.")
    value["assessment"] = ("not_applicable" if value.get("reason_code") == "not_applicable" else "manual") if rc == 2 else "automatic"
    if rc == 2:
        value["status"] = "unknown"
    return value


def restore(root, records):
    for entry in reversed(records):
        path = Path(entry["path"])
        before = entry["before"]
        current = entry_fingerprint(path, entry)
        if before is None:
            if current is not None:
                path.unlink()
        elif entry["metadata_only"]:
            if current is None or current[:2] != before[:2] or current[5] != before[5]:
                raise ValueError(f"백업 후 대상 파일이 바뀌었습니다: {path}")
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                info = os.fstat(fd)
                if [info.st_dev, info.st_ino] != before[:2]:
                    raise ValueError(f"복구 대상이 바뀌었습니다: {path}")
                if current[2:4] != before[2:4]:
                    os.fchown(fd, *before[2:4])
                os.fchmod(fd, before[4])
                for key in set(os.listxattr(fd)) - before[6].keys():
                    os.removexattr(fd, key)
                for key, value in before[6].items():
                    if current[6].get(key) != value:
                        os.setxattr(fd, key, bytes.fromhex(value))
            finally:
                os.close(fd)
        elif current is None or current[2:] != before[2:]:
            source = root / entry["payload"]
            if entry_fingerprint(source, entry)[2:] != before[2:]:
                raise ValueError(f"백업 사본이 바뀌었습니다: {source.name}")
            with tempfile.TemporaryDirectory(dir=path.parent, prefix=".cce-restore-") as directory:
                staged = Path(directory) / "original"
                subprocess.run(["cp", "-a", "--", source, staged], check=True)
                os.replace(staged, path)


def describe(code, title, script, raw):
    metadata = json.loads(raw)
    consent = metadata["consent_flag"]
    command = ["sudo", f"fix/{script}", "--apply"]
    if consent:
        command.append(consent)
    for item in metadata["inputs"]:
        if item["required"]:
            command.extend([f"--{item['name']}", f"<{item['name']}>"])
    return {
        "schema_version": 1,
        "contract_version": 2,
        "code": code,
        "title": title,
        **metadata,
        "requires_consent": consent is not None,
        "command_template": metadata.get("command_template", command),
        "rollback_command": metadata.get(
            "rollback_command", command[:2] + ["--rollback", "--backup-id", "<backup_id>"]
        ),
    }


def rewrite(path, transform, value):
    text = path.read_bytes().decode("utf-8")
    lines = text.splitlines(keepends=True)
    if transform == "umask":
        for change in value.split():
            number, mask = change.split(":")
            index = int(number) - 1
            original = lines[index]
            line = re.fullmatch(
                r"(\s*(?:UMASK|umask)[ \t]+)([0-7]+)([ \t]*;?[ \t]*(?:#[^\r\n]*)?\r?\n?)", original
            )
            if not line or line[2] != mask:
                raise ValueError(f"계획 이후 UMASK가 바뀌었습니다: {path}:{number}")
            lines[index] = line[1] + format(int(mask, 8) | 0o22, "03o") + line[3]
    elif transform == "trust":
        lines = ["# CCE disabled: " + line if any(word.startswith("+") for word in line.split("#", 1)[0].split())
                 else line for line in lines]
    elif transform == "nis":
        # Drop only the nis source and its associated NSS actions, preserving comments.
        source = re.compile(r"(?<!\S)nis(?=[ \t\[]|$)(?:[ \t]*\[[^\]]*\])*[ \t]*")
        for index, line in enumerate(lines):
            body, marker, comment = line.partition("#")
            database, colon, sources = body.partition(":")
            if not colon:
                continue
            updated = source.sub("", sources)
            if sources != updated:
                if not updated.strip():
                    lines[index] = "# CCE disabled: " + line
                else:
                    lines[index] = database + colon + updated + marker + comment
    elif transform == "inetd":
        service = re.compile(value)
        for index, line in enumerate(lines):
            fields = line.split("#", 1)[0].split()
            if fields and service.fullmatch(fields[0].split("/", 1)[0]):
                lines[index] = "# CCE disabled: " + line
    elif transform == "xinetd":
        service = re.compile(value)
        selected = False
        for index, line in enumerate(lines):
            active = line.split("#", 1)[0].strip()
            section = re.fullmatch(r"service\s+([^\s{}]+)\s*\{?", active)
            if section:
                selected = bool(service.fullmatch(section[1]))
            elif active == "}":
                selected = False
            elif selected and re.fullmatch(r"disable\s*=\s*no", active):
                lines[index] = re.sub(r"^(\s*disable\s*=\s*)no", r"\g<1>yes", line)
    else:
        raise ValueError("지원하지 않는 설정 변경입니다.")
    updated = "".join(lines)
    if updated == text and transform != "trust":
        raise ValueError(f"변경 대상 설정을 찾지 못했습니다: {path}")
    return updated.encode("utf-8")


def main():
    action, *args = sys.argv[1:]
    if action == "describe":
        print(json.dumps(describe(*args), ensure_ascii=False))
        return
    if action == "compare":
        left, right = args
        def contents(name):
            return sys.stdin.buffer.read() if name == "-" else Path(name).read_bytes()
        sys.exit(0 if contents(left) == contents(right) else 1)
    if action == "policy":
        code, raw = args
        values = json.loads(raw)
        allowed = {"U-18": {"shadow_policy"}, "U-62": {"login_banner"},
                   "linux.auditd.service": {"install_package"}}.get(code, set())
        if not isinstance(values, dict) or values.keys() - allowed:
            raise ValueError("해당 항목에서 지원하지 않는 정책 키입니다.")
        if code == "U-18":
            value = values.get("shadow_policy", "")
            if "shadow_policy" in values and value not in ("inspect", "enforce-0400"):
                raise ValueError("shadow_policy는 inspect 또는 enforce-0400이어야 합니다.")
            print(value)
        elif code == "U-62":
            banner = values.get("login_banner", "Authorized access only. Activity may be monitored.")
            if (not isinstance(banner, str) or not banner.strip() or len(banner.encode()) > 4096
                    or "\\" in banner or any(ord(char) < 32 and char != "\n" for char in banner)):
                raise ValueError("login_banner는 이스케이프 없는 일반 문구로 지정하세요.")
            print(banner.rstrip())
        elif code == "linux.auditd.service":
            install = values.get("install_package", True)
            if type(install) is not bool:
                raise ValueError("install_package는 불리언이어야 합니다.")
            print("true" if install else "false")
        return
    if action == "check":
        print(json.dumps(checked_result(args[0], int(args[1]), sys.stdin.read()), ensure_ascii=False))
        return
    if action == "not-applicable":
        sys.exit(0 if json.load(sys.stdin)["assessment"] == "not_applicable" else 1)
    if action == "nis-only":
        report = json.load(sys.stdin)
        issues = [item for item in report["evidence_items"] if item["result"] != "pass"]
        eligible = (report["reason_code"] == "nis_reference_requires_review" and len(issues) == 1
                    and issues[0]["key"] == "nis.nsswitch"
                    and all(re.fullmatch(r"[^:\s]+:nis", ref) for ref in issues[0]["observed"].splitlines())
                    and issues[0]["observed"])
        sys.exit(0 if eligible else 1)
    if action == "status":
        print(json.load(sys.stdin)["status"])
        return
    if action == "failed-facts":
        for item in json.load(sys.stdin).get("evidence_items", []):
            if item.get("result") == "fail":
                values = [item[key] for key in ("key", "source", "observed", "expected")]
                if any(not isinstance(value, str) or any(ord(char) < 32 for char in value) for value in values):
                    raise ValueError("자동 조치에서 사용할 수 없는 점검 근거입니다.")
                print(*values, sep="\t")
        return
    if action == "items":
        for item in json.load(sys.stdin).get("evidence_items", []):
            if all(isinstance(item.get(key), str) for key in ("key", "observed", "result")):
                print(*(item[key].replace("\t", " ").replace("\n", " ")
                        for key in ("key", "observed", "result")), sep="\t")
        return
    if action == "report":
        code, title, operation, outcome, reason, backup_id, changed, rollback = args
        before, after, message, *plan = sys.stdin.read().split("\0")[:-1]
        before = json.loads(before) if before else None
        after = json.loads(after) if after else None
        observed = after or before or {}
        print(json.dumps({
            "schema_version": 1, "contract_version": 2, "code": code, "scope": "Linux", "title": title,
            "operation": operation, "outcome": outcome, "reason_code": reason,
            "status": observed.get("status", "unknown"), "assessment": observed.get("assessment", "error"),
            "backup_id": backup_id or None, "changed": changed == "true", "rollback": rollback,
            "before": before, "after": after, "plan": plan, "message": message,
            "evidence": message, "evidence_items": observed.get("evidence_items", []),
        }, ensure_ascii=False))
        return
    root, code = Path(args[0]), args[1]
    private(root)
    if action == "init":
        save(root, {"contract_version": 2, "code": code, "state": "pending", "files": []})
        return
    data = json.loads((root / "manifest.json").read_text())
    if data["contract_version"] != 2 or data["code"] != code:
        raise ValueError("백업의 계약 버전 또는 항목이 다릅니다.")
    records = data["files"]
    if action == "backup":
        _, _, filename, payload, kind = args
        path = Path(filename)
        if not path.is_absolute() or path.parent.resolve() != path.parent:
            raise ValueError(f"검증할 수 없는 백업 경로: {path}")
        if any(entry["path"] == filename for entry in records):
            raise ValueError(f"중복 백업 경로: {path}")
        allow_link = kind == "link"
        if allow_link and (code != "U-62" or path.name not in {"issue", "issue.net"}):
            raise ValueError("로그인 배너 경로만 링크 백업을 지원합니다.")
        entry = {"path": filename, "payload": payload, "metadata_only": kind == "metadata",
                 "allow_link": allow_link}
        before = entry_fingerprint(path, entry)
        entry["before"] = before
        if before is not None and kind in {"file", "link"}:
            subprocess.run(["cp", "-a", "--", path, root / payload], check=True)
            if entry_fingerprint(root / payload, entry)[2:] != before[2:] or entry_fingerprint(path, entry) != before:
                raise ValueError(f"백업 중 파일이 바뀌었습니다: {path}")
        records.append(entry)
        save(root, data)
    elif action in {"rewrite", "verify-before"}:
        path = Path(args[2])
        entry, = (item for item in records if item["path"] == str(path) and not item["metadata_only"])
        if entry_fingerprint(path, entry) != entry["before"]:
            raise ValueError(f"백업 이후 대상 파일이 바뀌었습니다: {path}")
        if action == "rewrite":
            sys.stdout.buffer.write(rewrite(path, *args[3:]))
    elif action == "metadata":
        _, _, filename, uid, mode = args
        entry, = (item for item in records if item["path"] == filename and item["metadata_only"])
        path = Path(filename)
        before = entry["before"]
        if before is None or entry_fingerprint(path, entry) != before:
            raise ValueError(f"백업 이후 대상 파일이 바뀌었습니다: {path}")
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            if [info.st_dev, info.st_ino] != before[:2]:
                raise ValueError(f"변경 대상이 바뀌었습니다: {path}")
            if info.st_uid != int(uid):
                os.fchown(fd, int(uid), -1)
            os.fchmod(fd, int(mode, 8) & before[4])
        finally:
            os.close(fd)
    elif action == "seal":
        for entry in records:
            entry["after"] = entry_fingerprint(Path(entry["path"]), entry)
        data["state"] = "applied"
        save(root, data)
    elif action in {"validate", "restore"}:
        if action == "validate" or args[2] == "explicit":
            if data["state"] != "applied":
                raise ValueError("적용이 완료된 백업만 복구할 수 있습니다.")
            for entry in records:
                if entry_fingerprint(Path(entry["path"]), entry) != entry["after"]:
                    raise ValueError(f"적용 이후 파일이 바뀌었습니다: {entry['path']}")
        if action == "restore":
            restore(root, records)
            data["state"] = "restoring"
            save(root, data)
    elif action == "restored":
        data["state"] = "restored"
        save(root, data)
    else:
        raise ValueError("지원하지 않는 백업 작업입니다.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError, subprocess.CalledProcessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(3)
