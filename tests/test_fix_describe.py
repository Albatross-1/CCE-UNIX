import json
import os
from pathlib import Path
import re
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
AUTO = "01 02 03 04 06 12 14 16 17 18 19 20 21 22 24 27 29 30 31 34 36 37 38 43 44 52 62 67".split()
MANUAL = "05 07 08 09 10 11 13".split()
GUIDE_ONLY = "15 23 25 26 28 32 33 35 39 40 41 42 45 46 47 48 49 50 51 53 54 55 56 57 58 59 60 61 63 64 65 66".split()
CONSENT = {
    "U-01": "--accept-access-impact",
    "U-03": "--accept-access-impact",
    "U-06": "--accept-access-impact",
    "U-18": "--accept-shadow-group-impact",
    "U-20": "--accept-access-impact",
    **dict.fromkeys(("U-27", "U-34", "U-36", "U-38", "U-43", "U-44", "U-52"),
                    "--accept-access-impact"),
}


class FixDescribeTest(unittest.TestCase):
    def test_every_entry_point_describes_its_contract(self):
        expected = {f"U-{number}": "auto" for number in AUTO}
        expected.update({f"U-{number}": "manual" for number in MANUAL + GUIDE_ONLY})
        expected["linux.auditd.service"] = "auto"
        found = set()
        for script in sorted((ROOT / "fix").glob("*-fix.sh")):
            with self.subTest(script=script.name):
                result = subprocess.run(
                    ["bash", str(script), "--describe"], check=True,
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, stdin=subprocess.DEVNULL,
                    env={**os.environ, "ETC_DIR": "/nonexistent/cce-test"},
                )
                self.assertEqual(result.stderr, "")
                report = json.loads(result.stdout)
                code = report["code"]
                self.assertNotIn(code, found)
                found.add(code)
                self.assertEqual(report["schema_version"], 1)
                self.assertEqual(report["contract_version"], 2)
                self.assertEqual(report["mode"], expected[code])
                self.assertEqual(report["requires_consent"], code in CONSENT)
                self.assertEqual(report["consent_flag"], CONSENT.get(code))
                self.assertTrue(report["description"].strip())
                self.assertTrue(report["impact"].strip())
                guide_only = code.startswith("U-") and code[2:] in GUIDE_ONLY
                self.assertIs(report.get("guide_only", False), guide_only)
                command = ["sudo", f"fix/{script.name}", "--apply"]
                if code in CONSENT:
                    command.append(CONSENT[code])
                for item in report["inputs"]:
                    self.assertEqual(
                        set(item), {"name", "format", "description", "example", "required"}
                    )
                    self.assertIsInstance(item["required"], bool)
                    if guide_only:
                        self.assertTrue(all(item[key].strip() for key in item if key != "required"))
                    if item["required"]:
                        command.extend([f"--{item['name']}", f"<{item['name']}>"])
                if guide_only:
                    self.assert_guide_commands(report)
                    continue
                self.assertEqual(report["command_template"], command)
                self.assertEqual(
                    report["rollback_command"],
                    command[:2] + ["--rollback", "--backup-id", "<backup_id>"],
                )
        self.assertEqual(found, set(expected))
        self.assertEqual(found - {"linux.auditd.service"}, {
            script.stem for script in (ROOT / "check").glob("U-*.sh")
        })

    def assert_guide_commands(self, report):
        inputs = {item["name"] for item in report["inputs"]}
        self.assertEqual(len(inputs), len(report["inputs"]))
        variants = report.get("platform_commands", [])
        self.assertIsInstance(variants, list)
        platforms = [item["platform"] for item in variants]
        self.assertTrue(all(platform.strip() for platform in platforms))
        self.assertEqual(len(set(platforms)), len(platforms))
        used = set()
        for variant in [report, *variants]:
            for key in ("command_template", "rollback_command"):
                command = variant[key]
                self.assertIsInstance(command, list)
                self.assertTrue(command)
                self.assertTrue(all(isinstance(arg, str) and arg.strip() for arg in command))
                self.assertFalse(any("-fix.sh" in arg for arg in command))
                used.update(re.findall(r"<([^<>]+)>", " ".join(command)))
        self.assertEqual(used, inputs)

    def test_describe_rejects_operational_arguments(self):
        script = ROOT / "fix" / "U-01-fix.sh"
        for args in (("--describe", "--apply"), ("--apply", "--describe")):
            with self.subTest(args=args):
                result = subprocess.run(
                    ["bash", str(script), *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True,
                )
                self.assertEqual(result.returncode, 2)
                self.assertFalse(json.loads(result.stdout)["changed"])


if __name__ == "__main__":
    unittest.main()
