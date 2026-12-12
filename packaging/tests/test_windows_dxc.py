"""The Windows DXC pin names one compiler per architecture and keeps the x64 payload allowlist."""

import json
from pathlib import Path
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[2]
PIN = ROOT / "packaging/windows/dxc.json"


class WindowsDxcTests(unittest.TestCase):
    def test_pin_names_native_x64_and_arm64_libraries(self):
        """x64 keeps dxcompiler.dll; ARM64 also pins the dxil.dll that compiler loads."""
        pin = json.loads(PIN.read_text())
        self.assertEqual(pin["library"], "dxcompiler.dll")
        self.assertRegex(pin["archive_sha256"], r"^[0-9a-f]{64}$")
        self.assertEqual(set(pin["architectures"]), {"x64", "arm64"})
        for arch, names in (("x64", ["dxcompiler.dll"]), ("arm64", ["dxcompiler.dll", "dxil.dll"])):
            entry = pin["architectures"][arch]
            self.assertEqual(entry["archive_directory"], f"bin/{arch}")
            self.assertEqual(sorted(entry["files"]), sorted(names))
            for digest in entry["files"].values():
                self.assertRegex(digest, r"^[0-9a-f]{64}$")

    def test_x64_payload_allowlist_stays_the_compiler_dll(self):
        """Published x64 packages still require only dxcompiler.dll beside the executables."""
        completed = subprocess.run(
            ["bash", "-lc", "source packaging/common/stage-payload.sh && windows_runtime_libraries"],
            cwd=ROOT, check=True, capture_output=True, text=True,
        )
        self.assertEqual(completed.stdout.split(), ["dxcompiler.dll"])
