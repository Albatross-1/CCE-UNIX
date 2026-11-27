"""Evaluate the access rules of local Net-SNMP agents."""

from collections import namedtuple
from pathlib import Path
import re
import string

from cce_common import (
    Network, Unverified, include_paths, option_values, process_args, process_environment,
    read_text, restricted_source,
)


SNMP_NAMES = r"(?:snmpd|snmptrapd|snmp|net-snmpd?|snmpdx)"
Community = namedtuple("Community", "secret host source")
User = namedtuple("User", "name level source")
Config = namedtuple("Config", "communities users credentials legacy")
TOKEN = re.compile(r'''"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)'|((?!['"])(?:\\.|[^\\\s])+)''')
LEVELS = {"auth": "auth", "priv": "priv", "noauth": "noauth",
          "authnopriv": "auth", "authpriv": "priv", "noauthnopriv": "noauth"}


def snmp_state():
    return Network(check_boot=True).service(SNMP_NAMES, {161, 162}, {"tcp", "udp"})


def snmp_service(audit, _args):
    state = snmp_state()
    passed = not (state.active or state.enabled or state.listeners)
    observed = "활성 유닛 {}개, 활성화된 유닛 {}개, 리스너 {}개".format(len(state.active), len(state.enabled), len(state.listeners))
    audit.record("snmp.service", "systemctl, ss", "SNMP 서비스 비활성", observed, passed)


def snmp_tokens(line, source):
    tokens = []
    rest = line.lstrip()
    while rest and not rest.startswith("#"):
        match = TOKEN.match(rest)
        if not match:
            raise Unverified(source, "Net-SNMP 설정 줄의 토큰을 해석할 수 없습니다.")
        value = next(group for group in match.groups() if group is not None)
        tokens.append(re.sub(r"\\(.)", r"\1", value))
        rest = rest[match.end():].lstrip()
    return tokens


def snmp_lines(path, ancestors=()):
    resolved = path.resolve()
    if resolved in ancestors or len(ancestors) >= 32:
        raise Unverified(path, "Net-SNMP include 순환 또는 과도한 중첩을 확인했습니다.")
    for number, line in enumerate(read_text(path).splitlines(), 1):
        source = "{}:{}".format(path, number)
        words = snmp_tokens(line, source)
        if not words:
            continue
        directive, *args = words
        name = directive.lower()
        if name in {"includefile", "includedir"} and len(args) == 1:
            pattern = args[0] + "/*.conf" if name == "includedir" else args[0]
            for included in include_paths(pattern, source, optional=name == "includedir"):
                yield from snmp_lines(included, ancestors + (resolved,))
        elif name.startswith(("include", "[")):
            raise Unverified(source, "Net-SNMP 설정의 include 또는 설정 유형을 수동 확인해야 합니다.")
        else:
            yield name, args, source


def snmp_config_files(pid):
    args = process_args(pid)[1:]
    if any(arg.startswith(("-n", "--")) for arg in args):
        raise Unverified("snmpd", "기본 구성 이름을 바꾸거나 설정을 덮어쓰는 실행 옵션을 수동 확인해야 합니다.")
    explicit = [Path(name) for option in option_values(args, "-c") for name in option.split(",")]
    if any(not path.is_absolute() for path in explicit):
        raise Unverified("snmpd", "상대 설정 경로를 수동 확인해야 합니다.")
    if "-C" in args:
        if not explicit:
            raise Unverified("snmpd", "기본 설정을 끈 에이전트의 설정 파일을 확인하지 못했습니다.")
        return explicit

    env_path = Path("/proc") / str(pid) / "environ"
    env = process_environment(pid, ("HOME", "SNMPCONFPATH", "SNMP_PERSISTENT_DIR", "SNMP_PERSISTENT_FILE"))
    custom = env.get("SNMPCONFPATH")
    if custom is None:
        directories = ["/etc/snmp", "/usr/share/snmp", "/usr/lib/snmp", "/usr/lib64/snmp", "/usr/local/share/snmp"]
        if "HOME" in env:
            directories.append(str(Path(env["HOME"]) / ".snmp"))
    else:
        directories = custom.split(":")
    persistent = [env["SNMP_PERSISTENT_DIR"]] if "SNMP_PERSISTENT_DIR" in env else [
        "/var/lib/net-snmp", "/var/lib/snmp", "/var/net-snmp",
    ]
    if any(not Path(directory).is_absolute() for directory in directories + persistent):
        raise Unverified(env_path, "Net-SNMP의 상대 설정 검색 경로를 수동 확인해야 합니다.")
    paths = [Path(directory) / name for directory in directories for name in (
        "snmp.conf", "snmp.local.conf", "snmpd.conf", "snmpd.local.conf",
    )]
    for path in paths[:]:
        if path.name in {"snmp.conf", "snmp.local.conf"} and path.is_file():
            for directive, values, source in snmp_lines(path):
                if directive == "persistentdir":
                    if len(values) != 1 or not Path(values[0]).is_absolute():
                        raise Unverified(source, "Net-SNMP 영구 설정 디렉터리를 확인해야 합니다.")
                    persistent.append(values[0])
    paths.extend(Path(directory) / "snmpd.conf" for directory in persistent)
    if "SNMP_PERSISTENT_FILE" in env:
        path = Path(env["SNMP_PERSISTENT_FILE"])
        if not path.is_absolute():
            raise Unverified(env_path, "Net-SNMP의 상대 영구 파일 경로를 수동 확인해야 합니다.")
        paths.append(path)
    return list(dict.fromkeys(explicit + [path for path in paths if path.exists() or path.is_symlink()]))


def usm_user(args, source):
    if len(args) >= 2 and args[0] == "-s" and args[1].lower() == "usm":
        args = args[2:]
    if not args or args[0].startswith("-"):
        raise Unverified(source, "Net-SNMP 사용자 보안 모델을 수동 확인해야 합니다.")
    level = LEVELS.get(args[1].lower(), "auth") if len(args) > 1 else "auth"
    return User(args[0], level, source)


def parse_snmp(paths):
    communities = []
    users = []
    credentials = {}
    groups = []
    access = []
    legacy = []
    for path in paths:
        for directive, args, source in snmp_lines(path):
            if directive in {"rocommunity", "rwcommunity", "rocommunity6", "rwcommunity6", "authcommunity"}:
                values = args[1:] if directive == "authcommunity" else args
                if not values:
                    raise Unverified(source, "SNMP Community 설정 구문을 해석할 수 없습니다.")
                communities.append(Community(values[0], values[1] if len(values) > 1 else "default", source))
            elif directive in {"com2sec", "com2sec6"}:
                values = args[2:] if args[:1] == ["-Cn"] else args
                if len(values) != 3:
                    raise Unverified(source, "com2sec 설정 구문을 해석할 수 없습니다.")
                communities.append(Community(values[2], values[1], source))
            elif directive in {"rouser", "rwuser", "authuser"}:
                users.append(usm_user(args[1:] if directive == "authuser" else args, source))
            elif directive == "group" and len(args) == 3:
                if args[1].lower() in {"v1", "v2c"}:
                    legacy.append(source)
                groups.append(args)
            elif directive == "access" and len(args) == 8:
                access.append((args, source))
            elif directive == "createuser":
                values = args[2:] if args[:1] == ["-e"] else args
                if len(values) < 3:
                    raise Unverified(source, "SNMPv3 createUser 설정 구문을 해석할 수 없습니다.")
                credentials.setdefault(values[0], []).append((values[1:], source))
            elif directive in {"group", "access", "authgroup", "authaccess", "setaccess", "vacmgroup", "vacmaccess"}:
                raise Unverified(source, "복합 SNMP VACM 규칙을 수동 확인해야 합니다.")
    for (group, _context, model, level, _prefix, read, write, notify), source in access:
        if (read, write, notify) == ("none", "none", "none"):
            continue
        if model.lower() in {"v1", "v2c"}:
            legacy.append(source)
        for name, member_model, user in groups:
            if name == group and model.lower() in {"any", member_model.lower()}:
                if member_model.lower() == "usm" and level.lower() in LEVELS:
                    users.append(User(user, LEVELS[level.lower()], source))
                elif member_model.lower() not in {"v1", "v2c"}:
                    raise Unverified(source, "지원 범위 밖의 SNMP VACM 보안 모델입니다.")
    return Config(communities, users, credentials, legacy)


def agents(audit):
    state = snmp_state()
    if not (state.active or state.enabled or state.listeners):
        audit.record("snmp.service", "systemctl, ss", "SNMP 미사용 또는 기준에 맞는 설정", "SNMP 비활성", True)
        return
    pids = set()
    for listener in state.listeners:
        owners = {pid for name, pid in listener.processes if name == "snmpd"}
        if not owners or any(name == "snmptrapd" for name, _ in listener.processes):
            audit.unverified("snmp.listener", Unverified("ss", "포트 {} 리스너의 SNMP 정책을 수동 확인해야 합니다.".format(listener.port)))
        pids.update(owners)
    if not pids:
        audit.unverified("snmp.service", Unverified("systemctl, ss", "구성된 SNMP 서비스의 실행 중인 에이전트를 확인하지 못했습니다."))
    for pid in sorted(pids):
        try:
            paths = snmp_config_files(pid)
            if not paths:
                raise Unverified("snmpd", "실행 중인 에이전트의 설정 파일을 찾지 못했습니다.")
            yield parse_snmp(paths)
        except Unverified as error:
            audit.unverified("snmp.configuration", error)


def snmp_version(audit, _args):
    for config in agents(audit):
        legacy = config.legacy + [item.source for item in config.communities]
        if legacy:
            for source in dict.fromkeys(legacy):
                audit.record("snmp.version", source, "SNMPv3 전용", "v1/v2c 설정 존재", False)
        elif config.users:
            audit.record("snmp.version", config.users[0].source, "SNMPv3 전용", "v3 규칙만 확인", True)
        else:
            audit.unverified("snmp.version", Unverified("snmpd.conf", "SNMPv3 접근 규칙을 확인하지 못했습니다."))


def strong_secret(value):
    if value.lower() in {"public", "private"} or not re.search(r"[a-zA-Z]", value) or not re.search(r"[0-9]", value):
        return False
    return len(value) >= 10 or len(value) >= 8 and any(char in string.punctuation for char in value)


def check_secret(audit, source, kind, value):
    passed = strong_secret(value)
    audit.record("snmp." + kind, source, "영문·숫자 10자 이상 또는 영문·숫자·특수문자 8자 이상, 기본값 금지",
                 "복잡도 충족" if passed else "복잡도 미충족", passed)


def snmp_complexity(audit, _args):
    for config in agents(audit):
        for item in config.communities:
            check_secret(audit, item.source, "community", item.secret)
        if not (config.communities or config.users):
            audit.unverified("snmp.credentials", Unverified("snmpd.conf", "사용 중인 SNMP 인증 설정을 확인하지 못했습니다."))
        for user in dict.fromkeys(config.users):
            if user.level == "noauth":
                audit.record("snmp.passphrase", user.source, "SNMPv3 인증 적용", "인증 없는 접근 허용", False)
                continue
            credentials = config.credentials.get(user.name, [])
            if len(credentials) != 1 or any(token in {"-l", "-m"} for token in credentials[0][0]):
                audit.unverified("snmp.passphrase", Unverified(user.source, "SNMPv3 원본 인증 암호의 복잡도는 등록 근거에서 수동 확인해야 합니다."))
                continue
            values, source = credentials[0]
            check_secret(audit, source, "passphrase", values[1])
            if len(values) >= 4:
                check_secret(audit, source, "privacy_passphrase", values[3])
            elif user.level == "priv" and len(values) < 3:
                audit.record("snmp.privacy_passphrase", source, "SNMPv3 암호화 자격 설정", "암호화 설정 없음", False)


def snmp_access(audit, _args):
    for config in agents(audit):
        for item in config.communities:
            passed = restricted_source(item.host)
            audit.record("snmp.source", item.source, "특정 호스트 또는 네트워크에서만 접근", "출발지 제한" if passed else "출발지 제한 미확인", passed)
        for user in config.users:
            audit.record("snmp.vacm", user.source, "인증된 v3 사용자별 접근 정책", "요구 보안 수준=" + user.level, user.level in {"auth", "priv"})
        if not (config.communities or config.users) or (config.legacy and not config.communities):
            audit.unverified("snmp.access", Unverified("snmpd.conf", "SNMP 접근 정책과 출발지 매핑을 수동 확인해야 합니다."))
