import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class CheckDetails(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.etc = Path(directory.name)
        (self.etc / "pam.d").mkdir()
        (self.etc / "security").mkdir()

    def report(self, code, setup=""):
        # Load the real check, replacing only root access and host service probes.
        script = ROOT / "check" / (code + ".sh")
        source = script.read_text().replace('cce_run_check "$@"', '''
cce_root() { return 0; }
''' + setup + '\ncce_run_check')
        run = subprocess.run(["bash", "-c", source.replace('${BASH_SOURCE[0]}', '$0'), str(script)],
                             cwd=ROOT, env={**os.environ, "ETC_DIR": str(self.etc), "CCE_U02_CONFIG_ONLY": "1"},
                             text=True, capture_output=True)
        self.assertEqual(run.returncode, 1, run.stderr)
        result = json.loads(run.stdout)
        snippet = result["fix_snippet"]
        self.assertIn("재시작: 불필요", snippet["lines"][0])
        self.assertTrue(any(line.startswith("# 주의!") for line in snippet["lines"]))
        commands = [line for line in snippet["lines"] if not line.startswith("#")]
        self.assertEqual(len(commands), 1)
        self.assertIn("fix/" + code + "-fix.sh", commands[0])
        self.assertRegex(commands[0], r"   # 현재: .+$")
        return result, "\n".join(snippet["lines"])

    def test_ssh(self):
        result, lines = self.report("U-01", """
pgrep() { return 0; }
cce_cmd() { echo 'permitrootlogin yes'; }
check_telnet() { :; }
""")
        self.assertIn("PermitRootLogin no", lines)
        self.assertIn("--accept-access-impact", lines)
        self.assertEqual(result["verdict_reason"], "SSH root 로그인이 root 원격 접속 차단 기준을 어겨 취약입니다.")

    def test_password(self):
        for name in ("system-auth", "password-auth"):
            (self.etc / "pam.d" / name).write_text(
                "password requisite pam_pwquality.so\npassword required pam_pwhistory.so\npassword sufficient pam_unix.so\n")
        (self.etc / "security/pwquality.conf").write_text("minlen = 6\n")
        (self.etc / "security/pwhistory.conf").write_text("remember = 2\n")
        (self.etc / "login.defs").write_text("PASS_MAX_DAYS 100\nPASS_MIN_DAYS 0\n")
        result, lines = self.report("U-02")
        self.assertIn("minlen = 8   # 현재: 6", lines)
        self.assertIn("remember = 4", lines)
        self.assertIn("PASS_MAX_DAYS 90", lines)
        self.assertIn("PASS_MIN_DAYS 1", lines)
        self.assertEqual(lines.count("minlen = 8"), 1)
        self.assertIn("개가 비밀번호 복잡도(pam_pwquality)", result["verdict_reason"])

    def test_lockout(self):
        (self.etc / "pam.d/system-auth").write_text(
            "auth required pam_faillock.so preauth\nauth required pam_faillock.so authfail\n")
        (self.etc / "security/faillock.conf").write_text("deny = 15\nunlock_time = 300\n")
        result, lines = self.report("U-03")
        self.assertIn("deny = 10   # 현재: 15", lines)
        self.assertNotIn("unlock_time", lines)
        self.assertEqual(result["verdict_reason"].count("system-auth"), 1)
        self.assertNotIn("외 ", result["verdict_reason"])
        self.assertIn("정책이 계정 잠금 임계값", result["verdict_reason"])
