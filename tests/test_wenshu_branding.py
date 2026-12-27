from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class WenshuBrandingTests(unittest.TestCase):
    def test_candidate_mode_icons_are_kept(self):
        config = (ROOT / "rime-sandbox/rime_ice.custom.yaml").read_text(encoding="utf-8")
        self.assertIn("schema/zhung_icon: zh.ico", config)
        self.assertIn("schema/ascii_icon: en.ico", config)
        self.assertTrue((ROOT / "rime-sandbox/zh.ico").is_file())
        self.assertTrue((ROOT / "rime-sandbox/en.ico").is_file())
        self.assertTrue((ROOT / "rime-sandbox/caps.ico").is_file())

    def test_caps_lock_uses_caps_icon(self):
        rc = (ROOT / "dev/tray-brand/app.rc").read_text(encoding="utf-8")
        tray = (ROOT / "dev/tray-brand/src/main.rs").read_text(encoding="utf-8")
        self.assertIn('4 ICON "src/caps.ico"', rc)
        self.assertIn("VK_CAPITAL", tray)
        self.assertIn('"caps"', tray)

    def test_brand_phrase_hint_is_packaged(self):
        phrases = ROOT / "rime-sandbox/predict-phrases.txt"
        self.assertIn("文枢\t输入法\t0.08", phrases.read_text(encoding="utf-8"))
        builder = (ROOT / "packaging/build-release.ps1").read_text(encoding="utf-8")
        self.assertIn("predict-phrases.txt", builder)

    def test_settings_page_uses_wenshu_controls_only(self):
        page = (ROOT / "VMenuSettingsRs/src/pages/settings.rs").read_text(encoding="utf-8")
        self.assertNotIn("打开小狼毫原生设置", page)
        self.assertNotIn("find_deployer", page)
        self.assertIn("data::restart_input_server()", page)

    def test_settings_restarts_only_the_active_rime_server(self):
        data = (ROOT / "VMenuSettingsRs/src/pages/data.rs").read_text(encoding="utf-8")
        # Discovers both the branded and the upstream service names from live processes.
        self.assertIn("Get-Process -Name WenshuServer,WeaselServer", data)
        self.assertIn("active_rime_server", data)
        self.assertIn("restart_input_server", data)
        # Kills the single discovered PID, never every same-named image.
        self.assertIn('"/PID"', data)
        self.assertNotIn('"/IM"', data)


if __name__ == "__main__":
    unittest.main()
