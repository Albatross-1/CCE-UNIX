"""Durable state and JSON validation for the CCE fix entry points."""

import hashlib
import json
import os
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


def fingerprint(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or path.resolve() != path:
        raise ValueError(f"일반 단일 링크 파일이 필요합니다: {path}")
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(65536), b""):
            digest.update(block)
    return [info.st_dev, info.st_ino, info.st_uid, info.st_gid, stat.S_IMODE(info.st_mode),
            digest.hexdigest(), {key: os.getxattr(path, key).hex() for key in os.listxattr(path)}]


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
        current = fingerprint(path)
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
            if fingerprint(source)[2:] != before[2:]:
                raise ValueError(f"백업 사본이 바뀌었습니다: {source.name}")
            with tempfile.TemporaryDirectory(dir=path.parent, prefix=".cce-restore-") as directory:
                staged = Path(directory) / "original"
                subprocess.run(["cp", "--preserve=all", "--", source, staged], check=True)
                os.replace(staged, path)


def main():
    action, *args = sys.argv[1:]
    if action == "compare":
        left, right = args
        def contents(name):
            return sys.stdin.buffer.read() if name == "-" else Path(name).read_bytes()
        sys.exit(0 if contents(left) == contents(right) else 1)
    if action == "check":
        print(json.dumps(checked_result(args[0], int(args[1]), sys.stdin.read()), ensure_ascii=False))
        return
    if action == "status":
        print(json.load(sys.stdin)["status"])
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
        before = fingerprint(path)
        if before is not None and kind == "file":
            subprocess.run(["cp", "--preserve=all", "--", path, root / payload], check=True)
            if fingerprint(root / payload)[2:] != before[2:] or fingerprint(path) != before:
                raise ValueError(f"백업 중 파일이 바뀌었습니다: {path}")
        records.append({"path": filename, "before": before, "payload": payload, "metadata_only": kind == "metadata"})
        save(root, data)
    elif action == "metadata":
        _, _, filename, uid, mode = args
        entry, = (item for item in records if item["path"] == filename and item["metadata_only"])
        path = Path(filename)
        before = entry["before"]
        if fingerprint(path) != before or before is None:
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
            entry["after"] = fingerprint(Path(entry["path"]))
        data["state"] = "applied"
        save(root, data)
    elif action in {"validate", "restore"}:
        if action == "validate" or args[2] == "explicit":
            if data["state"] != "applied":
                raise ValueError("적용이 완료된 백업만 복구할 수 있습니다.")
            for entry in records:
                if fingerprint(Path(entry["path"])) != entry["after"]:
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
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.CalledProcessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(3)
