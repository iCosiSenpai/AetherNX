"""The website's page and script: wording that must agree with the apps, and the shelf's keyboard stop."""
import importlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PAGE = (ROOT / 'site' / 'index.html').read_text(encoding='utf-8')
SCRIPT = (ROOT / 'site' / 'app.js').read_text(encoding='utf-8')


class SiteTests(unittest.TestCase):
    def test_settings_window_is_called_settings(self):
        # macOS 26 names it Settings; the apps, the README and the docs say Settings -> <pane>
        self.assertNotIn('Preferences', PAGE)

    def test_macos_requirement_matches_the_built_in_engine(self):
        sys.path.insert(0, str(ROOT / 'scripts'))
        engine_adapters = importlib.import_module('engine_adapters')
        self.assertIn(f"macOS {engine_adapters.HORIZONNATIVE['macos_min']} or later", PAGE)

    def test_filter_leaves_the_shelf_a_tab_stop(self):
        # the filter hides spines, one of which holds the shelf's only tabindex 0: the shelf hands it on
        self.assertIn("dispatchEvent(new Event('filterchange'))", SCRIPT)
        self.assertIn("shelf.addEventListener('filterchange'", SCRIPT)


if __name__ == '__main__':
    unittest.main()
