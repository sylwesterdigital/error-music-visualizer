"""Exercise the release script's architecture gate without a signing identity."""
import subprocess
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/build-release.sh"


class ReleaseArchitectureTests(unittest.TestCase):
    def run_gate(self, missing):
        # Execute the gate from the actual build script. Use a path containing
        # whitespace so that a future quoting regression also fails this test.
        source = SCRIPT.read_text()
        section = source.split('[[ -x "$exe" ]]', 1)[1].split('\n', 1)[1]
        gate = section.split('/usr/libexec/PlistBuddy', 1)[0].rsplit('\n', 1)[0]
        harness = r"""
set -eu
exe="/test folder/Error.app/Contents/MacOS/Error"
missing="$1"
xcrun() {
    if [[ "$#" == 3 && "$1" == lipo && "$2" == "$exe" && "$3" == -info ]]; then
        echo 'architecture info'
        return 0
    fi
    if [[ "$#" != 5 || "$1" != lipo || "$2" != "$exe" || "$3" != -verify_arch || "$4" != arm64 || "$5" != x86_64 ]]; then
        echo 'invalid argument order' >&2
        return 64
    fi
    echo 'verified command arguments'
    [[ "$missing" == no ]]
}
"""
        return subprocess.run(
            ["/bin/bash", "-c", harness + gate + '\necho continue-to-signing\n', "verify", missing],
            text=True, capture_output=True,
        )

    def test_universal_proceeds(self):
        result = self.run_gate("no")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("verified command arguments", result.stdout)
        self.assertIn("continue-to-signing", result.stdout)

    def test_missing_architecture_blocks_signing(self):
        result = self.run_gate("yes")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("verified command arguments", result.stdout)
        self.assertIn("architecture info", result.stderr)
        self.assertNotIn("continue-to-signing", result.stdout)


if __name__ == "__main__":
    unittest.main()
