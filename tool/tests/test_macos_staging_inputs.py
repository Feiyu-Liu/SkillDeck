"""Run the same staging input check as the macOS Runner build phase."""
import base64
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = (Path(__file__).resolve().parents[2]
          / "skilldeck-app/macos/scripts/check_staging_inputs.sh")


@unittest.skipUnless(os.path.isfile("/bin/bash") and os.path.isfile("/usr/bin/base64"),
                     "requires the shell tools used by the macOS build")
class MacOSStagingInputsTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.config = self.root / "Runner/Configs/Staging.local.xcconfig"
        self.plist = self.root / "Runner/Staging.local.plist"
        self.config.parent.mkdir(parents=True)

    def invoke(self, **settings):
        return subprocess.run(
            ["/bin/bash", str(SCRIPT)],
            env={"PROJECT_DIR": str(self.root), "CONFIGURATION": "Release",
                 **settings},
            text=True, capture_output=True,
        )

    def test_production_without_staging_inputs_passes(self):
        self.assertEqual(self.invoke().returncode, 0)

    def test_each_stale_input_blocks_production_release(self):
        for path in (self.config, self.plist):
            with self.subTest(path=path.name):
                path.touch()
                result = self.invoke()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(path.name, result.stderr)
                path.unlink()

    def test_dangling_input_also_blocks_release(self):
        self.config.symlink_to("missing")
        self.assertNotEqual(self.invoke().returncode, 0)

    def test_staging_release_requires_define_and_matching_bundle_settings(self):
        self.config.touch()
        self.plist.touch()
        define = base64.b64encode(b"SKILLDECK_ENV=staging").decode()
        version = base64.b64encode(b"FLUTTER_VERSION=3.50.0").decode()
        settings = {
            "DART_DEFINES": f"{version},{define}",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.feiyuliu.skilldeck.staging",
            "INFOPLIST_FILE": "Runner/Staging.local.plist",
        }
        self.assertEqual(self.invoke(**settings).returncode, 0)
        for key in settings:
            with self.subTest(missing=key):
                incomplete = {k: v for k, v in settings.items() if k != key}
                self.assertNotEqual(self.invoke(**incomplete).returncode, 0)
        self.plist.unlink()
        self.assertNotEqual(self.invoke(**settings).returncode, 0)

    def test_debug_ignores_staging_inputs(self):
        self.config.touch()
        self.assertEqual(self.invoke(CONFIGURATION="Debug").returncode, 0)


if __name__ == "__main__":
    unittest.main()
