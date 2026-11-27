"""Check configured log destinations against the supplied logging policy."""

from pathlib import Path
import re
import stat
import time

from cce_common import Unverified, config_path, include_paths, option_values, process_args, read_text, require_root, run, split_config


SELECTOR = re.compile(r"(?:[\w*,]+\.(?:[!=]*\w+|\*))(?:;[\w*,]+\.(?:[!=]*\w+|\*))*", re.ASCII)
COMMENT = re.compile(r'("(?:\\.|[^"\\])*")|#.*')
INCLUDE = re.compile(r"include\s*\((.*)\)\s*", re.I)


def uncomment(line):
    return COMMENT.sub(lambda match: match[1] or "", line).strip()


def destination(value):
    if value.startswith(":omusrmsg:"):
        return value[len(":omusrmsg:"):]
    return value[1:] if value.startswith("-") else value


def route(line, source):
    fields = line.split(None, 1)
    if len(fields) != 2 or not SELECTOR.fullmatch(fields[0]):
        raise Unverified(source, "지원하는 rsyslog selector 및 목적지 구문을 확인하지 못했습니다.")
    action = fields[1].partition(";")[0].strip()
    if not re.fullmatch(r"(?:-?/[\w./-]+|@{1,2}[^\s;]+|\*|:omusrmsg:\*|[\w,-]+)", action):
        raise Unverified(source, "정적 rsyslog 로그 목적지를 확인하지 못했습니다.")
    return fields[0].lower(), destination(action)


def logging_policy(path):
    rules = set()
    persistent_journal = False
    for line in read_text(path).splitlines():
        line = uncomment(line)
        if not line:
            continue
        if line.split() == ["journal", "persistent"]:
            persistent_journal = True
        else:
            rules.add(route(line, path))
    if not rules and not persistent_journal:
        raise Unverified(path, "확인할 로그 정책이 없습니다.", "invalid_logging_policy")
    return sorted(rules), persistent_journal


def rsyslog_statements(path):
    pending = []
    for line in read_text(path).splitlines():
        line = uncomment(line)
        if not line:
            continue
        if pending or re.match(r"^(?:module|global|include)\s*\(", line, re.I):
            pending.append(line)
            if line.endswith(")"):
                yield " ".join(pending)
                pending.clear()
        else:
            yield line
    if pending:
        raise Unverified(path, "여러 줄의 rsyslog 지시어를 해석할 수 없습니다.")


def rsyslog_rules(path, ancestors=()):
    resolved = path.resolve()
    if resolved in ancestors or len(ancestors) >= 32:
        raise Unverified(path, "rsyslog include 순환 또는 과도한 중첩을 확인했습니다.")
    for line in rsyslog_statements(path):
        if line.lower().startswith("$includeconfig"):
            words = split_config(line, path)
            if len(words) != 2:
                raise Unverified(path, "rsyslog IncludeConfig 구문을 해석할 수 없습니다.")
            sources = include_paths(words[1], path, optional=any(marker in words[1] for marker in "*?["))
        elif line.lower().startswith("include"):
            match = INCLUDE.fullmatch(line)
            attributes = re.compile(r'\b(file|mode)\s*=\s*"([^"\\]*)"')
            values = dict(attributes.findall(match[1])) if match else {}
            if "file" not in values or attributes.sub("", match[1]).strip():
                raise Unverified(path, "동적 rsyslog include를 수동 확인해야 합니다.")
            sources = include_paths(values["file"], path, optional=values.get("mode") == "optional")
        elif re.match(r"^(?:module|global)\s*\(", line, re.I):
            if re.search(r"ruleset\s*=", line, re.I):
                raise Unverified(path, "별도 rsyslog ruleset의 적용 범위를 수동 확인해야 합니다.")
            continue
        elif re.match(r"^\$(?:ModLoad|ActionFileDefaultTemplate|WorkDirectory|FileOwner|FileGroup|FileCreateMode|DirCreateMode|Umask)\b", line, re.I):
            continue
        else:
            yield route(line, path)
            continue
        for included in sources:
            yield from rsyslog_rules(included, ancestors + (resolved,))


def inspect_journal(audit):
    run("systemctl", "is-active", "--quiet", "systemd-journald.service")
    machine_id = read_text("/etc/machine-id").strip()
    if not re.fullmatch(r"[0-9a-f]{32}", machine_id):
        raise Unverified("/etc/machine-id", "영구 저널의 시스템 ID를 확인하지 못했습니다.")
    directory = Path("/var/log/journal") / machine_id
    if not directory.is_dir():
        audit.record("logging.journal", "/var/log/journal", "현재 부팅의 영구 저널 기록", "영구 저널 디렉터리 없음", False)
        return
    entries = run("journalctl", "--directory=" + str(directory), "--boot", "-n", "1", "--output=json", "--quiet", "--no-pager", allowed=(0, 1))
    recorded = entries.returncode == 0 and entries.stdout.lstrip().startswith("{")
    audit.record("logging.journal", "/var/log/journal", "현재 부팅의 영구 저널 기록", "기록 확인" if recorded else "기록 미확인", recorded)


def inspect_rsyslog(audit, required, has_journal):
    properties = run("systemctl", "show", "rsyslog.service", "-p", "ActiveState", "-p", "MainPID").stdout
    unit = dict(line.split("=", 1) for line in properties.splitlines() if "=" in line)
    pid = unit.get("MainPID", "")
    active = unit.get("ActiveState") == "active" and pid.isdecimal() and int(pid) > 0
    audit.record("logging.service", "systemctl", "rsyslog 실행 중", "실행 중" if active else "비활성", active)
    if not active:
        return
    args = process_args(pid)
    if Path(args[0]).name != "rsyslogd":
        raise Unverified("rsyslog.service", "실행 중인 rsyslog 프로세스를 확인하지 못했습니다.")
    paths = option_values(args[1:], "-f")
    if len(paths) > 1:
        raise Unverified("rsyslogd", "여러 rsyslog 설정 경로를 수동 확인해야 합니다.")
    path = config_path(paths[0] if paths else None, ("/etc/rsyslog.conf",))
    actual = set(rsyslog_rules(path))
    elapsed = run("ps", "-o", "etimes=", "-p", pid).stdout.strip()
    if not elapsed.isdecimal():
        raise Unverified("ps", "rsyslog 실행 경과 시간을 확인하지 못했습니다.")
    started = time.time() - int(elapsed) - 1
    durable = has_journal
    for selector, target in required:
        configured = (selector, target) in actual
        audit.record("logging.rule", path, "{} {}".format(selector, target), "정책 규칙과 일치" if configured else "정책 규칙 미확인", configured)
        if not configured:
            continue
        if target.startswith("@"):
            audit.unverified("logging.delivery", Unverified(path, "원격 수집기의 실제 수신 기록을 수동 확인해야 합니다."))
        elif target.startswith("/") and not target.startswith("/dev/"):
            durable = True
            try:
                metadata = Path(target).stat()
                recorded = stat.S_ISREG(metadata.st_mode) and metadata.st_size > 0 and metadata.st_mtime >= started
            except FileNotFoundError:
                recorded = False
            audit.record("logging.file", target, "rsyslog 시작 이후 기록된 로그 파일", "기록 확인" if recorded else "기록 미확인",
                         True if recorded else None)
    if not durable:
        raise Unverified(path, "콘솔이나 원격 수신지의 실제 기록을 수동 확인해야 합니다.")


def system_logging(audit, args):
    require_root()
    if not args.policy:
        raise Unverified("--policy", "조직에서 승인한 로깅 규칙과 저장 목적지를 입력해야 합니다.", "logging_policy_review_required")
    rules, journal = logging_policy(args.policy)
    if journal:
        try:
            inspect_journal(audit)
        except Unverified as error:
            audit.unverified("logging.journal", error)
    if rules:
        inspect_rsyslog(audit, rules, journal)
