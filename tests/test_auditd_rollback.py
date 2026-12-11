"""Integration fixtures for the auditd transaction with isolated kernel and package state."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
STUB = r'''
import json
import os
from pathlib import Path
import sys

state_path = Path(os.environ["AUDIT_TEST_STATE"])
state = json.loads(state_path.read_text())
config = Path(os.environ["ETC_DIR"]) / "audit"
name = Path(sys.argv[0]).name
args = sys.argv[1:]
cmd = args[0] if args else ""
package = "auditd" if state["apt"] else "audit"
manager = "apt-get" if state["apt"] else "dnf"
dependency = "libaudit-fixture"
installed = package in state["packages"]
arch = "amd64" if state["apt"] else "x86_64"
version = "1.0" if state["apt"] else "0:1.0-1"

if name == "systemctl":
    if cmd == "show":
        print("LoadState=" + ("loaded" if installed else "not-found"))
        print("UnitFileState=" + (("enabled" if state["enabled"] else "disabled") if installed else ""))
        print("ActiveState=" + ("active" if state["active"] else "inactive"))
        sys.exit(0 if installed else 1)
    if cmd in ("enable", "disable"):
        state["enabled"] = cmd == "enable"
    if cmd == "start":
        state["active"] = True
        state["kernel"].update(enabled=1, backlog_limit=8192, failure=1, daemon_present=True, rules=["aW5zdGFsbGVk"])
        (config / "audit.rules").write_text("changed by auditd")
elif name == "service":
    state["active"] = False
    state["kernel"]["daemon_present"] = False
elif name == "auditctl":
    print("enabled", state["kernel"]["enabled"])
    print("pid", 123 if state["active"] else 0)
elif name == "dpkg-query":
    if args[-1] == package:
        if installed:
            print("install ok installed\t" + version)
        sys.exit(0 if installed else 1)
    for key in sorted(state["packages"]):
        print(key, arch, version, "ii ", sep="\t")
elif name == "rpm" and cmd in ("-q", "-qa", "-qp"):
    if cmd == "-q":
        if installed:
            print("1.0-1.x86_64")
        sys.exit(0 if installed else 1)
    if cmd == "-qp":
        key = Path(args[-1]).stem
        print(key, arch, version, sep="\t")
    else:
        for key in sorted(state["packages"]):
            print(key, arch, version, "ii ", sep="\t")
elif name == manager:
    if cmd == "-s":
        for key in (dependency, package):
            print("Inst", key, "(1.0 Repository [amd64])")
            print("Conf", key, "(1.0 Repository [amd64])")
    elif cmd == "download":
        Path(args[-1].split(":")[0] + ".deb").touch()
    elif "--downloadonly" in args:
        target = Path(next(arg.split("=")[1] for arg in args if arg.startswith("--downloaddir=")))
        for key in (dependency, package):
            (target / (key + ".rpm")).touch()
elif name == "dpkg-deb":
    print("Package: " + Path(args[1]).stem)
    print("Architecture: " + arch)
    print("Version: " + version)
elif name in ("rpm", "dpkg"):
    if cmd in ("--install", "-i"):
        state["packages"].extend(Path(arg).stem for arg in args[1:])
        config.mkdir(exist_ok=True)
        (config / "audit.rules").write_text("fresh package rules")
    elif cmd in ("--purge", "-e"):
        for arg in args[1:]:
            key = arg.split(":")[0].split(".")[0]
            state["packages"].remove(key)

state_path.write_text(json.dumps(state))
'''

KERNEL = '''
import importlib
import json
import os
from pathlib import Path
import sys

sys.path.insert(0, str(Path(sys.argv[1]).parent))
module = importlib.import_module("fix_auditd_state")
path = Path(os.environ["AUDIT_TEST_STATE"])

def current():
    return json.loads(path.read_text())["kernel"]

def restore(baseline):
    state = json.loads(path.read_text())
    if not state["break_rollback"]:
        state["kernel"] = baseline
        path.write_text(json.dumps(state))

module.kernel_state = current
module.restore_kernel = restore
module.main(*sys.argv[2:])
'''


@unittest.skipUnless(os.geteuid() == 0, "requires root in an isolated fixture container")
class AuditdRollbackTest(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        root = Path(workspace.name)
        self.etc = root / "etc"
        self.etc.mkdir()
        self.state = root / "audit-state.json"
        self.backup = root / "backups"
        self.backup.mkdir(mode=0o700)
        tools = root / "bin"
        tools.mkdir()
        stub = tools / "stub"
        stub.write_text(f"#!{sys.executable}\n" + STUB)
        stub.chmod(0o755)
        for name in ("apt-get", "dnf", "dpkg", "dpkg-deb", "dpkg-query", "rpm", "systemctl", "auditctl", "service"):
            (tools / name).symlink_to(stub)
        kernel = root / "kernel.py"
        kernel.write_text(KERNEL)
        interpreter = tools / "python3"
        interpreter.write_text(
            '#!/bin/bash\nif [[ $2 == */fix_auditd_state.py ]]; then\n'
            f'    exec {sys.executable} -B {kernel} "${{@:2}}"\nfi\n'
            f'exec {sys.executable} "$@"\n'
        )
        interpreter.chmod(0o755)
        self.env = {**os.environ, "PATH": str(tools) + ":" + os.environ["PATH"],
                    "AUDIT_TEST_STATE": str(self.state), "ETC_DIR": str(self.etc)}
        apt = any(line.strip() in ('ID=ubuntu', 'ID=debian', 'ID="ubuntu"', 'ID="debian"')
                  for line in Path("/etc/os-release").read_text().splitlines())
        self.audit_package = "auditd" if apt else "audit"
        self.baseline = {
            "apt": apt, "packages": ["fixture-existing"], "enabled": False, "active": False,
            "break_rollback": False,
            "kernel": {"enabled": 0, "failure": 0, "daemon_present": False, "rate_limit": 23,
                       "backlog_limit": 64, "backlog_wait_time": 100, "rules": ["ZXhpc3Rpbmc="]},
        }

    def invoke(self, *options, check=False):
        script = "check/auditd.sh" if check else "fix/auditd-fix.sh"
        result = subprocess.run(
            ["bash", str(ROOT / script), *options], env=self.env, timeout=30,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True,
        )
        self.assertTrue(result.stdout, result.stderr)
        return result.returncode, json.loads(result.stdout), result.stderr

    def cycle(self, already_installed=False, broken=False):
        config = self.etc / "audit"
        if already_installed:
            self.baseline["packages"].append(self.audit_package)
            config.mkdir()
            (config / "audit.rules").write_text("original rules")
            (config / "relative").symlink_to("audit.rules")
        self.baseline["break_rollback"] = broken
        self.state.write_text(json.dumps(self.baseline))
        opts = ["--backup-root", str(self.backup)]
        self.assertEqual(self.invoke(check=True)[0], 1)
        self.assertEqual(self.invoke("--dry-run", *opts)[0], 0)
        self.assertEqual(json.loads(self.state.read_text()), self.baseline)
        rc, applied, stderr = self.invoke("--apply", *opts)
        self.assertEqual(rc, 0, (applied, stderr))
        self.assertEqual(self.invoke(check=True)[0], 0)
        backup = self.backup / "linux.auditd.service" / applied["backup_id"]
        manifest = json.loads((backup / "auditd-before" / "manifest.json").read_text())
        self.assertEqual(manifest["kernel"], self.baseline["kernel"])
        if not already_installed:
            planned = json.loads((backup / "auditd-transaction" / "manifest.json").read_text())["packages"]
            self.assertEqual({key.split(":")[0] for key in planned}, {self.audit_package, "libaudit-fixture"})
        rc, rolled, stderr = self.invoke("--rollback", "--backup-id", applied["backup_id"], *opts)
        if broken:
            self.assertEqual((rc, rolled["outcome"], rolled["rollback"]), (3, "rollback_incomplete", "failed"))
            self.assertIn("kernel", stderr)
        else:
            self.assertEqual((rc, rolled["outcome"], rolled["rollback"]), (0, "rolled_back", "restored"), stderr)
            self.assertEqual(json.loads(self.state.read_text()), self.baseline)
        self.assertEqual(self.invoke(check=True)[0], 1)
        if already_installed:
            self.assertEqual((config / "audit.rules").read_text(), "original rules")
            self.assertEqual(os.readlink(config / "relative"), "audit.rules")
        else:
            self.assertFalse(config.exists())

    def test_missing_package_and_dependency(self):
        self.cycle()

    def test_existing_package_and_configuration(self):
        self.cycle(already_installed=True)

    def test_mismatched_kernel_fails_rollback(self):
        self.cycle(broken=True)


if __name__ == "__main__":
    unittest.main()
