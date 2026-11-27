"""FTP service, shell, access restriction and root login checks."""

from collections import namedtuple
from pathlib import Path
import re

from cce_common import (
    Network, Unverified, config_path, include_paths, loopback, option_values,
    process_args, read_text, restricted_source, run, split_config,
)


FTP_NAMES = r"(?:ftp|ftpd|in\.ftpd|vsftpd|proftpd|pure-ftpd(?:-[\w-]+)?|wu-ftpd|gssftp|tnftpd|inetutils-ftpd)"
FTP = namedtuple("FTP", "name pid path options login_rules")


def ftp_state(network):
    return network.service(FTP_NAMES, {21, 990}, {"tcp"})


def legacy_ftp():
    sources = []
    files = [Path("/etc/inetd.conf")]
    files.extend(include_paths("/etc/inetd.d/*.conf", "/etc/inetd.d", optional=True))
    for path in files:
        for line in (read_text(path, optional=True) or "").splitlines():
            words = line.partition("#")[0].split()
            if len(words) >= 6 and (re.fullmatch(FTP_NAMES, words[0].rsplit(":", 1)[-1]) or
                                    any(re.fullmatch(FTP_NAMES, Path(word).name) for word in words[5:])):
                sources.append(path)
                break

    xinetd = Path("/etc/xinetd.conf")
    entries = (read_text(xinetd, optional=True) or "").splitlines()
    files = set(include_paths("/etc/xinetd.d/*", xinetd, optional=True))
    for line in entries:
        words = line.partition("#")[0].split()
        if len(words) == 2 and words[0] in {"includedir", "include"}:
            pattern = words[1] + "/*" if words[0] == "includedir" else words[1]
            files.update(include_paths(pattern, xinetd, optional=words[0] == "includedir"))
    for path in [xinetd] + sorted(files):
        if path != xinetd and (path.name.startswith(".") or path.name.endswith("~") or "." in path.name):
            continue
        text = "\n".join(line.partition("#")[0] for line in (read_text(path, optional=True) or "").splitlines())
        for match in re.finditer(r"(?m)^\s*service\s+(\S+)\s*\{([^{}]*)\}", text):
            name, options = match.groups()
            server = re.search(r"(?m)^\s*server\s*=\s*(\S+)", options)
            if re.fullmatch(FTP_NAMES, name) or (server and re.fullmatch(FTP_NAMES, Path(server[1]).name)):
                if not re.search(r"\bdisable\s*=\s*yes\b", options, re.I):
                    sources.append(path)
                    break
    return sources


def vsftpd_options(path, args):
    settings = {}
    lines = []
    for arg in args:
        if arg.startswith("-o"):
            lines.append(arg[2:])
        else:
            lines.extend(read_text(path).splitlines())
    if all(arg.startswith("-o") for arg in args):
        lines.extend(read_text(path).splitlines())
    for raw_line in lines:
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.partition("=")
        if not separator or not re.fullmatch(r"[a-z][a-z0-9_]*", key):
            raise Unverified(path, "vsftpd 설정 또는 실행 옵션을 해석할 수 없습니다.")
        settings[key] = value
    return settings


def proftpd_lines(path, ancestors=()):
    resolved = path.resolve()
    if resolved in ancestors or len(ancestors) >= 32:
        raise Unverified(path, "ProFTPD include 순환 또는 과도한 중첩을 확인했습니다.")
    for line in read_text(path).splitlines():
        words = split_config(line, path)
        if not words:
            continue
        if words[0].lower() != "include":
            yield words
            continue
        if len(words) != 2:
            raise Unverified(path, "ProFTPD Include 구문을 해석할 수 없습니다.")
        for included in include_paths(words[1], path, optional=True):
            yield from proftpd_lines(included, ancestors + (resolved,))


def proftpd_options(path, relevant, inspect_login=False, tls_module_loaded=False):
    settings = {}
    login_rules = None
    sections = []
    for words in proftpd_lines(path):
        line = " ".join(words)
        if line.startswith("<") and line.endswith(">"):
            tag = line[1:-1].lower().split()
            if not tag:
                raise Unverified(path, "ProFTPD 설정 블록을 해석할 수 없습니다.")
            if tag[0].startswith("/"):
                if not sections or sections.pop()[0] != tag[0][1:]:
                    raise Unverified(path, "ProFTPD 설정 블록을 해석할 수 없습니다.")
            else:
                if tag[0] in {"virtualhost", "anonymous"}:
                    raise Unverified(path, "ProFTPD 가상 호스트 또는 익명 세션의 설정은 수동 확인이 필요합니다.")
                sections.append(tag)
                if inspect_login and tag[0] == "limit" and "login" in tag[1:]:
                    if sections[:-1] not in ([], [["global"]]) or login_rules is not None:
                        raise Unverified(path, "중첩되거나 여러 개인 Limit LOGIN 정책을 수동 확인해야 합니다.")
                    login_rules = []
            continue

        key = words[0].lower()
        if key in relevant:
            scope = [tag for tag in sections if not (tls_module_loaded and tag == ["ifmodule", "mod_tls.c"])]
            if scope not in ([], [["global"]]) or not words[1:] or key in settings:
                raise Unverified(path, "중복되거나 조건부인 ProFTPD 지시어를 수동 확인해야 합니다.")
            settings[key] = " ".join(words[1:])
        if login_rules is not None and sections and sections[-1][0] == "limit" and "login" in sections[-1][1:]:
            login_rules.append(words)
    if sections:
        raise Unverified(path, "닫히지 않은 ProFTPD 설정 블록이 있습니다.")
    return settings, login_rules or []


def ftp_daemons(audit, state, proftpd_keys=(), inspect_login=False):
    instances = set()
    for listener in state.listeners:
        owners = {(name, pid) for name, pid in listener.processes if name in {"vsftpd", "proftpd"}}
        if not owners:
            audit.unverified("ftp.listener", Unverified("ss", "TCP {} 리스너의 FTP 설정을 확인해야 합니다.".format(listener.port)))
        instances.update(owners)
    if not state.listeners:
        audit.unverified("ftp.service", Unverified("systemctl, ss", "FTP 구성은 있으나 실행 중인 담당 리스너를 확인하지 못했습니다."))
    for name, pid in sorted(instances):
        try:
            args = process_args(pid)
            if Path(args[0]).name != name:
                args = systemd_ftp_args(name, pid, state)
            if name == "vsftpd":
                files = [arg for arg in args[1:] if not arg.startswith("-")]
                if len(files) > 1 or any(not arg.startswith("-o") for arg in args[1:] if arg.startswith("-")):
                    raise Unverified("vsftpd", "표준 범위를 벗어난 실행 옵션을 수동 확인해야 합니다.")
                path = config_path(files[0] if files else None, ("/etc/vsftpd.conf", "/etc/vsftpd/vsftpd.conf"))
                yield FTP(name, pid, path, vsftpd_options(path, args[1:]), [])
            else:
                files = option_values(args[1:], "-c")
                if len(files) > 1 or any(arg.startswith(("-D", "-S")) for arg in args[1:]):
                    raise Unverified("proftpd", "여러 설정 경로 또는 실행 시점 지시어를 수동 확인해야 합니다.")
                path = config_path(files[0] if files else None, ("/etc/proftpd.conf", "/etc/proftpd/proftpd.conf"))
                tls_module_loaded = False
                if "tlsengine" in proftpd_keys:
                    maps = read_text("/proc/{}/maps".format(pid))
                    tls_module_loaded = bool(re.search(r"/mod_tls\.so(?:\.|\s|$)", maps, re.M))
                settings, login_rules = proftpd_options(path, proftpd_keys, inspect_login, tls_module_loaded)
                yield FTP(name, pid, path, settings, login_rules)
        except Unverified as error:
            audit.unverified("ftp.configuration", error)


def systemd_ftp_args(name, pid, state):
    for unit in state.active:
        main_pid = run("systemctl", "show", "-p", "MainPID", "--value", unit).stdout.strip()
        if main_pid != str(pid):
            continue
        command = run("systemctl", "show", "-p", "ExecStart", "--value", unit).stdout
        match = re.search(r"argv\[\]=(.*?)\s+;", command)
        if command.count("argv[]=") == 1 and match and not re.search(r"[$%\\]", match[1]):
            args = split_config(match[1], unit)
            if args and Path(args[0]).name == name:
                return args
    raise Unverified(name, "현재 프로세스에 적용된 실행 인수를 확인하지 못했습니다.")


def ftp_unused(audit, state, legacy):
    if state.active or state.enabled or state.listeners or legacy:
        return False
    audit.record("ftp.service", "systemctl, ss, inetd, xinetd", "FTP 미사용 또는 기준에 맞는 설정", "FTP 비활성", True)
    return True


def boolean(options, key, default=False):
    return options.get(key, "YES" if default else "NO").upper() == "YES"


def encrypted_ftp(audit, _args):
    state = ftp_state(Network(check_boot=True))
    legacy = legacy_ftp()
    if ftp_unused(audit, state, legacy):
        return
    for source in legacy:
        audit.unverified("ftp.legacy", Unverified(source, "활성 FTP 항목의 암호화 여부를 수동 확인해야 합니다."))
    for daemon in ftp_daemons(audit, state, {"tlsengine", "tlsrequired", "tlsoptions"}):
        options = daemon.options
        if daemon.name == "vsftpd":
            override = options.get("user_config_dir")
            if override:
                audit.unverified("ftp.tls", Unverified(daemon.path, "사용자별 FTP 설정의 TLS 정책을 확인해야 합니다."))
                continue
            local_tls = not boolean(options, "local_enable") or all(
                boolean(options, key, True) for key in ("force_local_logins_ssl", "force_local_data_ssl")
            )
            anonymous_tls = all(boolean(options, key) for key in ("allow_anon_ssl", "force_anon_logins_ssl", "force_anon_data_ssl"))
            passed = boolean(options, "ssl_enable") and local_tls and (not boolean(options, "anonymous_enable", True) or anonymous_tls)
        else:
            required = options.get("tlsrequired", "off").lower()
            passed = options.get("tlsengine", "off").lower() == "on" and (
                required == "auth+data" or required == "on" and "allowperuser" not in options.get("tlsoptions", "").lower().split()
            )
        audit.record("ftp.tls", daemon.path, "모든 FTP 인증과 데이터에 TLS 강제", "TLS 강제" if passed else "TLS 강제 미확인", passed)


def ftp_shell(audit, _args):
    entry = run("getent", "passwd", "ftp", allowed=(0, 2))
    if entry.returncode == 2:
        audit.record("ftp.shell", "getent passwd ftp", "ftp 계정 없음 또는 로그인 불가 셸", "ftp 계정 없음", True)
        return
    fields = entry.stdout.rstrip("\n").split(":")
    if len(fields) != 7 or fields[0] != "ftp" or "\n" in fields[6]:
        raise Unverified("getent passwd ftp", "ftp 계정의 로그인 셸 필드를 해석할 수 없습니다.")
    shell = fields[6]
    allowed = {"/bin/false", "/usr/bin/false", "/sbin/nologin", "/usr/sbin/nologin", "/bin/nologin", "/usr/bin/nologin"}
    audit.record("ftp.shell", "getent passwd ftp", "false 또는 nologin", shell or "기본 로그인 셸", shell in allowed)


def proftpd_ip_limit(rules):
    order = ""
    deny_all = False
    allowed = []
    for words in rules:
        directive, *values = [word.lower() for word in words]
        if directive == "order":
            order = "".join(values)
        elif directive == "allow" and values[:1] == ["from"]:
            allowed.extend(address for word in values[1:] for address in word.split(",") if address)
        elif directive == "denyall" or directive == "deny" and values == ["from", "all"]:
            deny_all = True
        elif directive not in {"deny", "denyuser", "denygroup", "denyclass"}:
            return False
    return bool(allowed) and all(map(restricted_source, allowed)) and (order == "deny,allow" or order == "allow,deny" and deny_all)


def tcp_wrappers_limit(daemon):
    if not boolean(daemon.options, "tcp_wrappers"):
        return None
    maps = "/proc/{}/maps".format(daemon.pid)
    if not re.search(r"/libwrap\.so(?:\.|\s|$)", read_text(maps), re.M):
        raise Unverified(daemon.path, "실행 중인 vsftpd의 TCP Wrappers 적용 여부를 확인하지 못했습니다.")
    allowed = []
    denied = []
    for path, clients in (("/etc/hosts.allow", allowed), ("/etc/hosts.deny", denied)):
        for line in (read_text(path, optional=True) or "").splitlines():
            rule = line.partition("#")[0].strip()
            if not rule:
                continue
            daemons, separator, sources = rule.partition(":")
            names = re.split(r"[\s,]+", daemons.strip().lower())
            if not separator or any(name.startswith("/") or "@" in name for name in names):
                raise Unverified(path, "복합 TCP Wrappers 규칙을 수동 확인해야 합니다.")
            if set(names) & {"vsftpd", "all"}:
                if ":" in sources or "except" in sources.lower().split() or "except" in names:
                    raise Unverified(path, "복합 TCP Wrappers 규칙을 수동 확인해야 합니다.")
                clients.extend(re.split(r"[\s,]+", sources.strip()))
    return "all" in [address.lower() for address in denied] and all(map(restricted_source, allowed))


def ftp_access(audit, _args):
    state = ftp_state(Network(check_boot=True))
    legacy = legacy_ftp()
    if ftp_unused(audit, state, legacy):
        return
    if state.listeners and not legacy and all(loopback(listener.address) for listener in state.listeners):
        audit.record("ftp.source", "ss", "특정 출발지에서만 접속", "루프백 주소에만 바인딩", True)
        return
    for source in legacy:
        audit.unverified("ftp.legacy", Unverified(source, "inetd/xinetd의 FTP 접근 제어를 수동 확인해야 합니다."))
    for daemon in ftp_daemons(audit, state, inspect_login=True):
        try:
            passed = proftpd_ip_limit(daemon.login_rules) if daemon.name == "proftpd" else tcp_wrappers_limit(daemon)
            if not passed:
                raise Unverified(daemon.path, "데몬 설정에서 출발지 제한을 확인하지 못했습니다. 방화벽 등 적용 정책을 확인하세요.")
            audit.record("ftp.source", daemon.path, "특정 IP 또는 호스트만 허용", "출발지 허용 목록 적용", True)
        except Unverified as error:
            audit.unverified("ftp.source", error)


def listed_root(path, optional=True):
    content = read_text(path, optional=optional) or ""
    return any(line.partition("#")[0].strip() == "root" for line in content.splitlines())


def vsftpd_root_blocked(daemon):
    options = daemon.options
    if boolean(options, "anonymous_enable", True) and options.get("ftp_username") == "root":
        return daemon.path, False
    if not boolean(options, "local_enable"):
        return daemon.path, True
    if boolean(options, "userlist_enable"):
        path = config_path(options.get("userlist_file"), ("/etc/vsftpd.user_list", "/etc/vsftpd/user_list"))
        if listed_root(path, optional=False) == boolean(options, "userlist_deny", True):
            return path, True

    service = options.get("pam_service_name", "ftp")
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", service):
        raise Unverified(daemon.path, "vsftpd PAM 서비스 이름을 확인해야 합니다.")
    pam_path = Path("/etc/pam.d") / service
    for line in (read_text(pam_path, optional=True) or "").splitlines():
        words = split_config(line, pam_path)
        if not words or words[0].lstrip("-") != "auth":
            continue
        if len(words) > 3 and words[1] in {"required", "requisite"} and Path(words[2]).name == "pam_listfile.so":
            options = dict(word.split("=", 1) for word in words[3:] if "=" in word)
            file = options.get("file", "")
            if options.get("item") == "user" and options.get("sense") == "deny" and "apply" not in options and Path(file).is_absolute() and listed_root(file):
                return file, True
        if words[1:2] not in (["required"], ["requisite"]):
            break
    return daemon.path, None


def ftp_root_login(audit, _args):
    state = ftp_state(Network(check_boot=True))
    legacy = legacy_ftp()
    if ftp_unused(audit, state, legacy):
        return
    for source in legacy:
        audit.unverified("ftp.legacy", Unverified(source, "inetd/xinetd FTP의 root 차단 정책을 수동 확인해야 합니다."))
    for daemon in ftp_daemons(audit, state, {"rootlogin", "useftpusers"}):
        try:
            if daemon.name == "vsftpd":
                source, passed = vsftpd_root_blocked(daemon)
            else:
                source = daemon.path
                passed = daemon.options.get("rootlogin", "off").lower() == "off"
                if not passed and daemon.options.get("useftpusers", "on").lower() == "on":
                    source = "/etc/ftpusers"
                    passed = listed_root(source)
            audit.record("ftp.root", source, "root FTP 로그인 차단", "차단" if passed else "차단 설정 미확인", passed)
        except Unverified as error:
            audit.unverified("ftp.root", error)
