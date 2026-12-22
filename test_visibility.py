"""Check Python status wording with synthetic display lists only."""

import unittest
from unittest.mock import patch

from fix_vive_pro_direct_mode import enumerate_displays, visibility_message


class VisibilityTests(unittest.TestCase):
    def test_missing_enumerator_is_not_an_empty_list(self):
        with patch("fix_vive_pro_direct_mode.get_vfn", return_value=lambda *args: 0):
            private = enumerate_displays(None, 2)
        self.assertIn("unknown", visibility_message(private, (0, [])))

    def test_display_lists(self):
        pro = (0, [(1, 0xD222, 0xAA02)])
        other = (0, [(2, 0xD222, 0xAA01), (3, 0xD94D, 0xAA02)])
        empty = (0, [])
        error = (1, [])
        for private, public, expected in [
            (empty, empty, "No matching"),
            (other, other, "No matching"),
            (pro, empty, "HIDDEN"),
            (empty, pro, "desktop monitor"),
            (pro, pro, "Both display lists"),
            (error, pro, "unknown"),
            (pro, error, "unknown"),
        ]:
            with self.subTest(private=private, public=public):
                message = visibility_message(private, public)
                self.assertIn(expected, message)
                self.assertNotIn("Registration applied", message)
                self.assertNotIn("Unregistered", message)
