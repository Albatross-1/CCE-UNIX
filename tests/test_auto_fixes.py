"""Exercise the full fix contract against isolated files and service state."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SERVICES = {34: "finger", 36: "rsh", 38: "echo", 43: "ypbind", 44: "tftpd-hpa", 52: "telnet"}
TOOLS = r'''
import json
import os
from pathlib import Path
import sys

root = Path(os.environ["FIX_TEST_CASE"])
tool = Path(sys.argv[0]).name
args = sys.argv[1:]
units_file = root / "units"
units = json.loads(units_file.read_text())
if tool == "getent":
    if args[0] == "--":
        args = args[1:]
    for row in (root / "accounts").read_text().splitlines():
        if len(args) == 1 or args[1] in (row.split(":")[0], row.split(":")[2]):
            print(row)
elif tool == "su":
    print(str(root / "bin"), end="")
elif tool == "ss":
    pass
elif tool in ("pgrep", "ypwhich"):
    if tool == "ypwhich":
        print("ypbind not running")
    sys.exit(1)
elif tool == "systemctl":
    action = args[0]
    if action == "list-units":
        for name, (enable, active) in units.items():
            print(name, "loaded", active, "running")
    elif action == "list-unit-files":
        for name, (enable, active) in units.items():
            print(name, enable)
    elif action == "show":
        if args[-1] not in units:
            sys.exit(4)
        enable, active = units[args[-1]]
        if "CanReload" in args:
            print("yes")
        else:
            print("UnitFileState=" + enable)
            print("ActiveState=" + active)
    elif action == "is-active":
        sys.exit(0 if units.get(args[-1], [None, None])[1] == "active" else 3)
    elif action != "reload":
        key = args[-1]
        if action in ("start", "stop"):
            units[key][1] = "active" if action == "start" else "inactive"
        elif action == "enable":
            units[key][0] = "enabled-runtime" if "--runtime" in args else "enabled"
        else:
            units[key][0] = "disabled"
        units_file.write_text(json.dumps(units))
'''


@unittest.skipUnless(os.geteuid() == 0, "requires isolated root container")
class AutomaticFixTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.etc = self.root / "etc"
        self.home = self.root / "test-home"
        self.logs = self.root / "logs"
        self.bin = self.root / "bin"
        self.backup = self.root / "backups"
        for path in (self.etc, self.home, self.logs, self.bin):
            path.mkdir()
        self.units_file = self.root / "units"
        self.units_file.write_text("{}")
        self.configure_account("root", 0, self.home)
        self.write(self.etc / "nsswitch.conf", "passwd: files\n")
        tools = self.root / "stub"
        tools.write_text(f"#!{sys.executable}\n" + TOOLS)
        tools.chmod(0o755)
        for name in ("getent", "su", "ss", "systemctl", "pgrep", "ypwhich"):
            (self.bin / name).symlink_to(tools)
        self.env = {**os.environ, "ETC_DIR": str(self.etc), "CCE_LOG_DIR": str(self.logs),
                    "FIX_TEST_CASE": str(self.root), "PATH": str(self.bin) + ":" + os.environ["PATH"]}

    def configure_account(self, name, uid, home):
        (self.root / "accounts").write_text(f"{name}:x:{uid}:{uid}::{home}:/bin/bash\n")

    @staticmethod
    def write(path, contents, mode=0o644):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents)
        path.chmod(mode)
        return path

    def invoke(self, code, *, fix=False, args=()):
        command = ROOT / (("fix/U-%02d-fix.sh" if fix else "check/U-%02d.sh") % code)
        result = subprocess.run(
            ["bash", str(command), *args], env=self.env, timeout=30, text=True, capture_output=True,
        )
        self.assertTrue(result.stdout, result.stderr)
        return result.returncode, json.loads(result.stdout), result.stderr

    def cycle(self, code, capture):
        args = ("--unused",) if code == 36 else ()
        options = ("--backup-root", str(self.backup))
        initial = capture()
        rc, before, stderr = self.invoke(code, args=args)
        self.assertEqual((rc, before["status"]), (1, "fail"), (before, stderr))
        rc, preview, stderr = self.invoke(code, fix=True, args=options)
        self.assertEqual((rc, preview["operation"], preview["changed"]), (0, "dry-run", False), (preview, stderr))
        self.assertTrue(preview["plan"])
        self.assertEqual(capture(), initial)
        rc, describe, _ = self.invoke(code, fix=True, args=("--describe",))
        self.assertEqual((rc, describe["mode"], describe["contract_version"]), (0, "auto", 2))
        consent = ()
        if describe["requires_consent"]:
            rc, rejected, _ = self.invoke(code, fix=True, args=(*options, "--apply"))
            self.assertEqual((rc, rejected["changed"]), (2, False))
            self.assertEqual(capture(), initial)
            consent = (describe["consent_flag"],)
        rc, applied, stderr = self.invoke(code, fix=True, args=(*options, "--apply", *consent))
        self.assertEqual((rc, applied["outcome"], applied["changed"]), (0, "applied", True), (applied, stderr))
        self.assertNotEqual(capture(), initial)
        self.assertEqual(self.invoke(code, args=args)[0], 0)
        rc, rolled, stderr = self.invoke(code, fix=True, args=(*options, "--rollback", "--backup-id", applied["backup_id"]))
        self.assertEqual((rc, rolled["outcome"], rolled["rollback"]), (0, "rolled_back", "restored"), (rolled, stderr))
        self.assertEqual(capture(), initial)
        self.assertEqual(self.invoke(code, args=args)[:2], (1, before))

    def set_service(self, name, state=("enabled", "active"), suffix="service"):
        self.units_file.write_text(json.dumps({f"{name}.{suffix}": state}))

    def file_state(self, path):
        info = path.stat()
        return info.st_mode, info.st_uid, info.st_gid, path.read_bytes() if path.is_file() else None

    def test_u14_root_home_and_path(self):
        self.home.chmod(0o777)
        self.bin.chmod(0o777)
        self.cycle(14, lambda: (self.file_state(self.home), self.file_state(self.bin)))

    def test_u17_startup_files(self):
        path = self.write(self.etc / "init.d/demo", "#!/bin/sh\n", 0o777)
        self.cycle(17, lambda: self.file_state(path))

    def test_u24_user_environment(self):
        self.configure_account("test", 1200, self.home)
        path = self.write(self.home / ".profile", "export A=1\n", 0o666)
        os.chown(path, 1400, 1400)
        self.cycle(24, lambda: self.file_state(path))

    def test_u27_trust_file(self):
        self.set_service("rsh")
        path = self.write(self.etc / "hosts.equiv", "# keep\n+\nexample staff\n", 0o644)
        self.cycle(27, lambda: self.file_state(path))

    def test_u30_explicit_umask(self):
        login = self.write(self.etc / "login.defs", "UMASK 002 # login\n")
        shell = self.write(self.etc / "profile", "# keep\numask 000; # shell\numask 002\n")
        self.cycle(30, lambda: (self.file_state(login), self.file_state(shell)))

    def test_u31_account_home(self):
        with tempfile.TemporaryDirectory(dir="/home", prefix="cce-home-") as directory:
            home = Path(directory)
            home.chmod(0o777)
            self.configure_account("test", 1200, home)
            self.cycle(31, lambda: self.file_state(home))

    def test_u34_finger(self):
        self.set_service("finger", suffix="socket")
        path = self.write(self.etc / "inetd.conf", "finger stream tcp nowait nobody /sbin/finger\n")
        self.cycle(34, lambda: (self.units_file.read_text(), self.file_state(path)))

    def test_u36_r_services(self):
        self.set_service("rsh", state=("enabled-runtime", "active"))
        self.cycle(36, self.units_file.read_text)

    def test_u38_dos_services(self):
        self.set_service("echo", state=("disabled", "active"))
        self.cycle(38, self.units_file.read_text)

    def test_u43_nis(self):
        self.set_service("ypbind")
        self.cycle(43, self.units_file.read_text)

    def test_u43_nss_only(self):
        original = "passwd: files nis [NOTFOUND=return] sss # nis\nnetgroup: nis\n"
        path = self.write(self.etc / "nsswitch.conf", original)
        options = ("--backup-root", str(self.backup))
        self.assertEqual(self.invoke(43)[0], 2)
        self.assertEqual(self.invoke(43, fix=True, args=options)[0], 0)
        self.assertEqual(self.invoke(43, fix=True, args=(*options, "--apply"))[0], 2)
        self.assertEqual(path.read_text(), original)
        rc, report, err = self.invoke(43, fix=True, args=(*options, "--apply", "--accept-access-impact"))
        self.assertEqual(rc, 0, (report, err))
        self.assertEqual(self.invoke(43)[0], 0)
        self.assertEqual(path.read_text(), "passwd: files sss # nis\n# CCE disabled: netgroup: nis\n")
        rollback = (*options, "--rollback", "--backup-id", report["backup_id"])
        self.assertEqual(self.invoke(43, fix=True, args=rollback)[0], 0)
        self.assertEqual(path.read_text(), original)
        path.write_text("passwd: files nisplus\n")
        self.assertEqual(self.invoke(43, fix=True, args=options)[0], 2)

    def test_u38_allowed_services(self):
        self.set_service("chronyd")
        opts = ("--apply", "--accept-access-impact", "--backup-root", str(self.backup))
        allowed = ("--allow-services", "chronyd,systemd-resolved")
        self.assertEqual(self.invoke(38, fix=True, args=(*opts, "--allow-services", "named"))[0], 2)
        rc, report, err = self.invoke(38, fix=True, args=(*opts, *allowed))
        self.assertEqual((rc, report["outcome"]), (0, "no_change"), err)
        self.assertEqual(self.invoke(38, args=allowed)[0], 0)

    def test_u21_journald_only(self):
        self.set_service("systemd-journald")
        self.assertEqual(self.invoke(21)[0], 2)
        rc, report, err = self.invoke(21, fix=True, args=("--apply", "--backup-root", str(self.backup)))
        self.assertEqual((rc, report["outcome"], report["assessment"]), (0, "no_change", "not_applicable"), err)

    def test_u62_motd(self):
        self.env["CCE_U62_LOCAL_ONLY"] = "1"
        notice = "Authorized access only. Activity may be monitored.\n"
        for name in ("issue", "issue.net"):
            self.write(self.etc / name, notice)
        motd = self.write(self.etc / "motd", "Existing notice")
        self.cycle(62, lambda: self.file_state(motd))

    def test_u62_update_motd(self):
        self.env["CCE_U62_LOCAL_ONLY"] = "1"
        generated = self.write(self.root / "var/lib/update-motd/motd", "System updates available")
        link = self.etc / "motd"
        link.symlink_to(generated)
        notice = self.etc / "motd.d/00-cce-u62"
        notice.parent.mkdir()
        # Present the AL2023 link text while keeping the generated file inside the fixture.
        self.write(self.bin / "readlink", '#!/bin/bash\nif [[ $1 == -- && $2 == "$ETC_DIR/motd" ]]; then\n'
                   '  echo /var/lib/update-motd/motd\nelse exec /usr/bin/readlink "$@"; fi\n', 0o755)
        options = ("--backup-root", str(self.backup))
        rc, report, err = self.invoke(62, fix=True, args=(*options, "--apply"))
        self.assertEqual(rc, 0, (report, err))
        self.assertTrue(link.is_symlink())
        self.assertEqual(generated.read_text(), "System updates available")
        self.assertIn("Authorized access", notice.read_text())
        generated.write_text("New updates available")
        self.assertEqual(self.invoke(62)[0], 0)
        rc, again, _ = self.invoke(62, fix=True, args=(*options, "--apply"))
        self.assertEqual((rc, again["outcome"]), (0, "no_change"))
        generated.write_text("Linux 6.1")
        self.assertEqual(self.invoke(62)[0], 1)
        rollback = (*options, "--rollback", "--backup-id", report["backup_id"])
        self.assertEqual(self.invoke(62, fix=True, args=rollback)[0], 0)
        self.assertFalse(notice.exists())
        self.assertTrue(link.is_symlink())
        self.assertEqual(generated.read_text(), "Linux 6.1")

    def test_u62_rejects_unmanaged_link(self):
        target = self.write(self.root / "unrelated", "keep")
        (self.etc / "motd").symlink_to(target)
        (self.etc / "motd.d").mkdir()
        self.assertEqual(self.invoke(62, fix=True, args=("--apply", "--backup-root", str(self.backup)))[0], 2)
        self.assertEqual(target.read_text(), "keep")

    def test_u04_locked_prefix(self):
        self.write(self.etc / "passwd", "alice:x:1000:1000::/:/bin/bash\n")
        shadow = self.write(self.etc / "shadow", "alice:!locked:::::::\nbob:*disabled:::::::\n")
        self.assertEqual(self.invoke(4)[0], 0)
        shadow.write_text("alice:plain:::::::\n")
        self.assertEqual(self.invoke(4)[0], 1)

    def test_u02_without_password_logins(self):
        self.write(self.etc / "pam.d/common-password",
                   "password requisite pam_pwquality.so minlen=8 dcredit=-1 ucredit=-1 lcredit=-1 ocredit=-1 enforce_for_root\n"
                   "password required pam_pwhistory.so remember=4 enforce_for_root\npassword required pam_unix.so\n")
        self.write(self.etc / "login.defs", "PASS_MIN_DAYS 1\nPASS_MAX_DAYS 90\n")
        self.assertEqual(self.invoke(2)[0], 2)
        self.write(self.etc / "shadow", "alice:!!:::::::\n")
        rc, report, _ = self.invoke(2)
        self.assertEqual(rc, 0)
        self.assertEqual(report["evidence_items"][-1]["observed"], "비밀번호 로그인 계정 없음")

    def test_u44_tftp_and_talk(self):
        self.set_service("tftpd-hpa", state=("static", "active"))
        path = self.write(self.etc / "xinetd.d/talk", "service talk\n{\n  disable = no\n}\n")
        self.cycle(44, lambda: (self.units_file.read_text(), self.file_state(path)))

    def test_u52_telnet(self):
        self.set_service("telnet", state=("enabled", "inactive"))
        self.cycle(52, self.units_file.read_text)

    def test_u67_log_files(self):
        path = self.write(self.logs / "demo.log", "evidence\n", 0o666)
        os.chown(path, 1200, 1200)
        self.cycle(67, lambda: self.file_state(path))


if __name__ == "__main__":
    unittest.main()
