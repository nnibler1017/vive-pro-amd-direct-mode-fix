"""Offline CLI tests. Run with python -m unittest -v test_cli."""

import io
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

import fix_vive_pro_direct_mode as fix


class CommandLineTests(unittest.TestCase):
    def invoke(self, *args, platform="win32", pointer_size=8):
        output = io.StringIO()
        with patch.object(fix.sys, "argv", ["fix.py", *args]), \
                patch.object(fix.sys, "platform", platform), \
                patch.object(fix.ctypes, "sizeof", return_value=pointer_size), \
                patch.object(fix.ctypes, "WinDLL", create=True, side_effect=AssertionError), \
                patch.object(fix, "run", return_value=0) as run, \
                redirect_stdout(output), redirect_stderr(output):
            code = fix.main()
        return code, run, output.getvalue()

    def test_supported_modes(self):
        for args, status, undo in [((), False, False), (("--status",), True, False),
                                   (("--unregister",), False, True), (("--disable",), False, True)]:
            with self.subTest(args=args):
                code, run, _ = self.invoke(*args)
                self.assertEqual(code, 0)
                run.assert_called_once_with(status_only=status, unregister=undo)

    def test_help_never_touches_the_driver(self):
        for flag in ("-h", "--help"):
            code, run, text = self.invoke(flag)
            self.assertEqual(code, 0)
            self.assertIn("Usage", text)
            run.assert_not_called()

    def test_invalid_arguments_do_not_register(self):
        for args in [("--stats",), ("-Status",), ("--",), ("",), ("--unregister", "--status"),
                     ("--help", "--disable"), ("--status", "--status"), ("--unregister", "typo")]:
            with self.subTest(args=args):
                code, run, _ = self.invoke(*args)
                self.assertEqual(code, 2)
                run.assert_not_called()

    def test_unsupported_hosts(self):
        for platform, size in [("win32", 4), ("linux", 8)]:
            for args in [(), ("--status",), ("--unregister",)]:
                with self.subTest(platform=platform, size=size, args=args):
                    code, run, _ = self.invoke(*args, platform=platform, pointer_size=size)
                    self.assertEqual(code, 1)
                    run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
