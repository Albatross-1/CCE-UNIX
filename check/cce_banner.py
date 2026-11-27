"""Check configured warnings for local consoles and running network services."""

from pathlib import Path
import re

from cce_common import (
    Network, Unverified, config_path, include_paths, loopback, option_values,
    process_args, process_environment, read_text, run, split_config,
)
from cce_ftp import ftp_daemons, ftp_state


WARNING = re.compile(
    r"\bunauthori[sz]ed\b|\bauthori[sz]ed\s+(?:users?|personnel|access|use)\b|"
    r"\b(?:access|use)\s+(?:is\s+)?(?:restricted|prohibited)\b|"
    r"\b(?:access|activities|activity|use)\s+(?:may be|is|are)\s+(?:monitored|recorded|logged)\b|"
    r"(?:무단|비인가)\s*(?:접근|접속|사용|이용)|인가된\s*사용자|접근\s*금지|접속.{0,12}(?:기록|감시)",
    re.I,
)
DISCLOSURE = re.compile(
    r"\\[sSrvmoOn]|\$(?:\{?(?:mail_version|mail_name|version_number)\}?|v\b)|"
    r"\b(?:kernel|linux|ubuntu|debian|red hat|rocky|centos|openssh|vsftpd|proftpd|sendmail|postfix|exim|bind)"
    r"[ /:-]+(?:version\s+)?v?\d+\.\d+",
    re.I,
)


def warning(audit, service, source, text):
    text = text.strip()
    passed = bool(text and WARNING.search(text) and not DISCLOSURE.search(text))
    if passed:
        observed = "접근 제한 경고 문구 확인"
    elif DISCLOSURE.search(text):
        observed = "제품 또는 OS 정보 표시 설정 발견"
    else:
        observed = "접근 제한 경고 문구 미확인"
    audit.record("banner." + service, source, "시스템 정보 노출 없는 접근 제한 경고", observed, passed)


def warning_file(audit, service, path):
    if not Path(path).is_absolute():
        raise Unverified(service, "경고 배너 파일의 절대 경로를 확인하지 못했습니다.")
    warning(audit, service, path, read_text(path, optional=True) or "")


def unused(audit, service, state):
    if state.active or state.listeners:
        return False
    audit.record("banner." + service, "ss, systemctl", "서비스 미사용 또는 경고 배너 설정", "서비스 미사용", True)
    return True


def live_pids(state, names):
    return {pid for listener in state.listeners for name, pid in listener.processes if re.fullmatch(names, name)}


def ssh_banner_paths(path, ancestors=()):
    resolved = path.resolve()
    if resolved in ancestors or len(ancestors) >= 32:
        raise Unverified(path, "SSH Include 순환 또는 과도한 중첩을 확인했습니다.")
    for line in read_text(path).splitlines():
        match = re.match(r"^\s*(include|banner)\b\s*=?\s*(.*)", line, re.I)
        if not match:
            continue
        values = split_config(match[2], path)
        if match[1].lower() == "banner" and len(values) == 1:
            yield values[0]
        elif match[1].lower() == "include":
            for value in values:
                pattern = str(Path("/etc/ssh") / value)
                for included in include_paths(pattern, path, optional=True):
                    yield from ssh_banner_paths(included, ancestors + (resolved,))


def ssh_banner(audit, network):
    state = network.service(r"(?:ssh|sshd|sshd-session)", {22}, {"tcp"})
    if unused(audit, "ssh", state):
        return
    pids = live_pids(state, r"sshd")
    if not pids and not any(unit.endswith(".socket") for unit in state.active):
        raise Unverified("ss", "SSH 리스너를 담당하는 OpenSSH 프로세스를 확인하지 못했습니다.")
    configs = set()
    for pid in sorted(pids) or [None]:
        args = process_args(pid) if pid is not None else ["sshd"]
        title = re.match(r"^sshd: (.*?) \[listener\]", args[0])
        if title:
            args = split_config(title[1], "sshd")
        if not args or Path(args[0]).name != "sshd":
            raise Unverified("sshd", "현재 SSH 실행 옵션을 확인하지 못했습니다.")
        files = option_values(args[1:], "-f")
        if len(files) > 1:
            raise Unverified("sshd", "여러 SSH 설정 파일 옵션을 수동 확인해야 합니다.")
        path = config_path(files[0] if files else None, ("/etc/ssh/sshd_config",))
        overrides = tuple(option_values(args[1:], "-o"))
        configs.add((path, overrides))
    for path, overrides in sorted(configs):
        command = ["sshd", "-T", "-f", str(path)]
        for value in overrides:
            command.extend(("-o", value))
        output = run(*command).stdout
        effective = next((line.split(None, 1)[1] for line in output.splitlines() if line.startswith("banner ")), "none")
        candidates = {effective, *ssh_banner_paths(path)}
        if any(re.match(r"\s*include\b", value, re.I) for value in overrides):
            raise Unverified(path, "실행 인수에 지정된 SSH Include는 수동 확인이 필요합니다.")
        for candidate in sorted(candidates):
            if candidate.lower() == "none":
                warning(audit, "ssh", path, "")
            else:
                warning_file(audit, "ssh", candidate)


def telnet_banner(audit, network):
    names = r"(?:telnet|telnetd|in\.telnetd|inetutils-telnetd)"
    state = network.service(names, {23}, {"tcp"})
    if unused(audit, "telnet", state):
        return
    pids = live_pids(state, names)
    if not pids and not state.active and not any(
        name in {"inetd", "xinetd"} for listener in state.listeners for name, _ in listener.processes
    ):
        raise Unverified("ss", "TCP 23번 리스너의 Telnet 배너 설정을 확인해야 합니다.")
    paths = set()
    for pid in pids:
        args = process_args(pid)[1:]
        if any(arg.startswith(("-h", "--no-banner")) for arg in args):
            raise Unverified("telnetd", "기본 Telnet 배너를 끄는 실행 옵션이 있습니다.")
        paths.update(option_values(args, "-b") + [
            arg.partition("=")[2] for arg in args if arg.startswith("--banner=")
        ] or ["/etc/issue.net"])
    if not paths:
        paths.add("/etc/issue.net")
    for path in sorted(paths):
        warning_file(audit, "telnet", path)


def ftp_banner(audit, network):
    state = ftp_state(network)
    if unused(audit, "ftp", state):
        return
    for daemon in ftp_daemons(audit, state, {"displaylogin"}):
        if daemon.name == "vsftpd" and daemon.options.get("banner_file"):
            warning_file(audit, "ftp", daemon.options["banner_file"])
        elif daemon.name == "vsftpd":
            warning(audit, "ftp", daemon.path, daemon.options.get("ftpd_banner", ""))
        elif daemon.options.get("displaylogin"):
            warning_file(audit, "ftp", daemon.options["displaylogin"])
        else:
            warning(audit, "ftp", daemon.path, "")


def postfix_banner(audit, base):
    banner = run(*base, "-h", "-x", "smtpd_banner").stdout
    warning(audit, "smtp", "postconf smtpd_banner", banner)
    for line in run(*base, "-P", "-x").stdout.splitlines():
        parameter, separator, value = line.partition("=")
        if separator and parameter.strip().endswith("/smtpd_banner"):
            warning(audit, "smtp", "postfix master.cf", value)


def mail_banner(audit, network):
    names = r"(?:postfix|smtp|smtpd|sendmail|exim|exim4)"
    state = network.service(names, {25, 465, 587}, {"tcp"})
    if unused(audit, "smtp", state):
        return
    postfix_pids = set()
    for pid in live_pids(state, "master"):
        executable = (Path("/proc") / str(pid) / "exe").resolve()
        if "postfix" in executable.parts:
            postfix_pids.add(pid)
    postfix = bool(postfix_pids) or any(unit.startswith(("postfix.", "postfix@")) for unit in state.active)
    if postfix:
        directories = {process_environment(pid, ("MAIL_CONFIG",)).get("MAIL_CONFIG", "") for pid in postfix_pids}
        for directory in sorted(directories or {""}):
            if directory and not Path(directory).is_absolute():
                raise Unverified("postfix", "Postfix의 상대 설정 디렉터리를 수동 확인해야 합니다.")
            base = ["postconf", "-c", directory] if directory else ["postconf"]
            postfix_banner(audit, base)

    sendmail = any(unit.startswith("sendmail.") for unit in state.active) or bool(live_pids(state, "sendmail"))
    if sendmail:
        path = config_path(None, ("/etc/mail/sendmail.cf", "/etc/sendmail.cf"))
        match = re.search(r"(?m)^\s*O\s+SmtpGreetingMessage\s*=\s*(.*)$", read_text(path))
        warning(audit, "smtp", path, match[1] if match else "")

    exim = any(unit.startswith(("exim.", "exim4.")) for unit in state.active) or bool(live_pids(state, "exim4?"))
    if exim:
        program = "exim4" if "exim4.service" in state.active or live_pids(state, "exim4") else "exim"
        result = run(program, "-bP", "smtp_banner").stdout
        warning(audit, "smtp", program, result.partition("=")[2])

    known = {"master", "smtpd", "sendmail", "exim", "exim4"}
    if not (postfix or sendmail or exim) or any(not any(
        name in known and (name != "master" or pid in postfix_pids)
        for name, pid in listener.processes
    ) for listener in state.listeners):
        raise Unverified("ss", "일부 SMTP 리스너의 설정을 수동 확인해야 합니다.")


def dns_banner(audit, network):
    names = r"(?:named|named-chroot|bind9|unbound|dnsmasq)"
    state = network.service(names, {53}, {"tcp", "udp"})
    listeners = [listener for listener in state.listeners if not (
        loopback(listener.address) and listener.processes and
        all(name in {"systemd-resolve", "systemd-resolved"} for name, _ in listener.processes)
    )]
    state = state._replace(listeners=listeners)
    if unused(audit, "dns", state):
        return
    pids = live_pids(state, "named")
    if not pids or any(not any(name == "named" for name, _ in listener.processes) for listener in state.listeners):
        raise Unverified("ss", "BIND 이외의 DNS 서비스 또는 확인되지 않은 DNS 리스너를 수동 확인해야 합니다.")
    paths = set()
    for pid in pids:
        args = process_args(pid)[1:]
        files = option_values(args, "-c")
        if option_values(args, "-t") or len(files) > 1:
            raise Unverified("named", "BIND의 chroot 또는 여러 설정 파일 옵션을 수동 확인해야 합니다.")
        paths.add(config_path(files[0] if files else None, ("/etc/named.conf", "/etc/bind/named.conf")))
    for path in sorted(paths):
        output = run("named-checkconf", "-p", "-x", str(path)).stdout
        match = re.search(r'(?m)^\s*version\s+"([^"\n]*)"\s*;', output)
        warning(audit, "dns", path, match[1] if match else "")


def login_warnings(audit, _args):
    network = Network()
    for path in ("/etc/issue", "/etc/motd"):
        try:
            warning_file(audit, "console", path)
        except Unverified as error:
            audit.unverified("banner.console", error)
    for service, check in (("ssh", ssh_banner), ("telnet", telnet_banner), ("ftp", ftp_banner),
                           ("smtp", mail_banner), ("dns", dns_banner)):
        try:
            check(audit, network)
        except Unverified as error:
            audit.unverified("banner." + service, error)
