"""Source contracts for the teen-mode removal; not a substitute for device testing."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'App'
API = (APP / 'APIClient.swift').read_text(encoding='utf-8')
BROWSE = (APP / 'BrowseViews.swift').read_text(encoding='utf-8')
SETTINGS = (APP / 'SettingsView.swift').read_text(encoding='utf-8')


class TeenRemovalContracts(unittest.TestCase):
    def test_no_teen_ui_or_state_remains(self):
        for text in (API, BROWSE, SETTINGS):
            for banned in ('青少年', 'isTeenModeEnabled', 'teenMode = ', 'setTeenMode('):
                self.assertNotIn(banned, text)

    def test_no_category_or_source_gate(self):
        self.assertNotIn('acceptsCategory', API)
        self.assertNotIn('adultCategories', API)
        self.assertNotIn('unsafeCategory })', API)

    def test_protocol_requests_full_catalogue(self):
        self.assertIn('"y": "0"', API)

    def test_server_categories_keep_original_order_and_all_rows(self):
        self.assertIn('categories = allCategories.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }', BROWSE)

    def test_sources_still_enabled_by_server_configuration(self):
        self.assertIn('video.sources.removeAll { !sourceEnabled($0.id, config: config) }', API)
        self.assertIn('"xm3u8": "src1", "hema": "src2", "xiaocao": "src7"', API)

    def test_settings_no_longer_declares_password_flow(self):
        self.assertNotIn('showPassword', SETTINGS)
        self.assertNotIn('SecureField("口令"', SETTINGS)


if __name__ == '__main__':
    unittest.main(verbosity=2)
