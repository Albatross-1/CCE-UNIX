import json
from pathlib import Path
import subprocess
import unittest


class U16Result(unittest.TestCase):
    def report(self, metadata, count=1):
        # Exercise the U-16 check with synthetic stat data, without requiring root.
        result = subprocess.run(
            ["bash", "-c", """
                source check/lib/load.sh result linux modes
                cce_root() { return 0; }
                cce_file_stat() { echo "$fixture"; }
                fixture=$1
                for ((n=0; n<$2; n++)); do cce_metadata_check U-16; done
                cce_finish "$([[ $cce_failed == true ]] && echo fail || echo pass)" test test
            """, "U-16.sh", metadata, str(count)],
            cwd=Path(__file__).resolve().parents[1], stdout=subprocess.PIPE, universal_newlines=True, check=True,
        )
        return json.loads(result.stdout)

    def test_violation(self):
        report = self.report("1000 0 666", 32)
        rows = report["observations"]
        self.assertEqual(len(rows), 30)
        self.assertEqual(rows[-1]["target"], "(생략)")
        self.assertTrue(rows[0]["decisive"])
        self.assertIs(rows[0]["ok"], False)
        for row in rows:
            for field in ("target", "current", "expected", "note"):
                self.assertLessEqual(len(row[field] or ""), 200)
        self.assertTrue(0 < len(report["verdict_reason"]) <= 600)
        snippet = report["fix_snippet"]
        self.assertEqual(snippet["language"], "shell")
        self.assertTrue(0 < len(snippet["title"]) <= 200)
        lines = snippet["lines"]
        self.assertEqual(len(lines), 20)
        self.assertEqual(lines[-1], "# … 외 46줄은 현재 상태 표를 참고해 같은 방식으로 고치세요.")
        self.assertEqual(report["verdict_reason"].count("/etc/passwd"), 1)
        self.assertEqual(rows[0]["note"], "/etc/passwd 소유자·권한")
        self.assertEqual(lines[0], "# 실행: 모든 서버 | 재시작: 불필요")
        self.assertTrue(any(line.startswith("chmod ") for line in lines))
        for line in lines:
            self.assertLessEqual(len(line), 200)
            if not line.startswith("#"):
                self.assertRegex(line, r"^(chown|chmod) .+   # 현재: .+$")

    def test_pass(self):
        report = self.report("0 0 644")
        self.assertIs(report["observations"][0]["ok"], True)
        self.assertIsNone(report["fix_snippet"])
