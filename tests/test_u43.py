import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

CHECK = Path(__file__).resolve().parents[1] / "check/U-43.sh"


@unittest.skipUnless(os.geteuid() == 0, "U-43 requires root; run in the isolated image")
class NisAssessmentTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.bin = self.work / "bin"
        self.bin.mkdir()
        self.libs = self.work / "libs"
        self.libs.mkdir()
        scripts = {
            "ss": "exit 0",
            "systemctl": 'if [[ $1 == list-units && ${NIS_ACTIVE:-0} == 1 ]]; then printf "%s\\n" "ypbind.service loaded active running NIS"; fi',
            "pgrep": 'if [[ ${NIS_PROCESS:-0} == 1 ]]; then printf "%s\\n" "47 ypbind"; else exit 1; fi',
            "ypwhich": '''if [[ ${NIS_BOUND:-0} == 1 ]]; then echo nis-fixture; else echo "Domain not bound" >&2; exit 1; fi''',
        }
        for name, script in scripts.items():
            path = self.bin / name
            path.write_text(f"#!/bin/bash\n{script}\n")
            path.chmod(0o755)
        for name in ("passwd", "group", "shadow"):
            (self.work / name).touch()

    def run_check(self, config, **overrides):
        (self.work / "nsswitch.conf").write_text(config)
        env = {**os.environ, "ETC_DIR": str(self.work), "NIS_LIB_DIRS": str(self.libs),
               "PATH": f"{self.bin}:{os.environ['PATH']}", **overrides}
        result = subprocess.run(["bash", CHECK], env=env, text=True, capture_output=True, timeout=25)
        return result.returncode, json.loads(result.stdout)

    def test_nss_reference_alone_is_manual_with_separate_evidence(self):
        rc, report = self.run_check("netgroup: nis [NOTFOUND=return] files # nisplus\n")
        self.assertEqual((rc, report["reason_code"]), (2, "nis_reference_requires_review"))
        items = {item["key"]: item["observed"] for item in report["evidence_items"]}
        self.assertEqual(items["nis.nsswitch"], "netgroup:nis")
        self.assertEqual(items["nis.module"], "없음")
        self.assertEqual(items["nis.binding"], "없음")
        (self.libs / "libnss_nis.so.2").touch()
        rc, report = self.run_check("netgroup: nis\n")
        self.assertEqual(rc, 2)
        self.assertTrue(any(item["observed"] == "libnss_nis.so.2" for item in report["evidence_items"]))

    def test_active_unit_process_or_binding_is_a_failure(self):
        for key in ("NIS_ACTIVE", "NIS_PROCESS", "NIS_BOUND"):
            with self.subTest(signal=key):
                rc, report = self.run_check("netgroup: files\n", **{key: "1"})
                self.assertEqual((rc, report["status"]), (1, "fail"))

    def test_no_reference_or_activity_passes(self):
        rc, report = self.run_check("netgroup: files # nis\n")
        self.assertEqual((rc, report["status"]), (0, "pass"))


if __name__ == "__main__":
    unittest.main()
