import os
from pathlib import Path
import socket
import subprocess
import tempfile
import unittest


class SetupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.profile = self.home / ".switchblade-gif-plugin"
        self.profile.mkdir()
        self.overrides = self.profile / "config/overrides.tsv"
        binary = self.home / ".build/Switchblade Dev.app/Contents/MacOS/switchblade-dev"
        binary.parent.mkdir(parents=True)
        binary.write_text('#!/bin/bash\necho "$@" >> "$HOME/calls"\necho gif-search\n')
        binary.chmod(0o700)

    def setup_plugin(self):
        command = Path(__file__).resolve().parents[1] / "native/try.command"
        return subprocess.run(
            [str(command), "--setup"],
            env=dict(os.environ, HOME=str(self.home), SWITCHBLADE_SOURCE=str(self.home)),
            capture_output=True,
            text=True,
        )

    def test_running_profile_blocks_all_writes(self):
        with socket.socket(socket.AF_UNIX) as listener:
            listener.bind(str(self.profile / "control.sock"))
            listener.listen()
            result = self.setup_plugin()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Quit Switchblade Dev", result.stderr)
            self.assertFalse((self.home / "calls").exists())
            self.assertEqual(list(self.profile.iterdir()), [self.profile / "control.sock"])

    def test_existing_alias_keeps_its_target(self):
        self.overrides.parent.mkdir()
        original = "A\t  GiF  \tapp:/Applications/Example.app\n"
        self.overrides.write_text(original)
        result = self.setup_plugin()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.overrides.read_text(), original)


if __name__ == "__main__":
    unittest.main()
