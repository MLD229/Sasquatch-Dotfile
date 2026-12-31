"""Météo : courbe horaire + daily + is_day, même requête open-meteo."""
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import sysinfo  # noqa: E402


class WeatherCurveTest(unittest.TestCase):
    def setUp(self):
        sysinfo._wx_cache.update({"at": 0.0, "city": None, "data": None})

    def fake(self, url, timeout=6):
        if "geocoding" in url:
            return {"results": [{"latitude": 45.76, "longitude": 4.83,
                                 "name": "Lyon"}]}
        self.assertIn("hourly=temperature_2m", url.replace("%2C", ","))
        return {
            "current": {"temperature_2m": -1.2, "weather_code": 73, "is_day": 0},
            "hourly": {"time": ["2026-12-31T%02d:00" % h for h in range(24)],
                       "temperature_2m": [-1.0] * 24,
                       "weather_code": [73] * 24},
            "daily": {"time": ["2026-12-31", "2027-01-01", "2027-01-02"],
                      "weather_code": [73, 2, 0],
                      "temperature_2m_max": [1.4, 4.6, 6.2],
                      "temperature_2m_min": [-2.6, -1.2, 0.4]},
        }

    def test_curve_payload(self):
        with mock.patch.object(sysinfo, "_get_json", self.fake):
            d = sysinfo.weather("Lyon")
        self.assertTrue(d["ok"])
        self.assertFalse(d["is_day"])
        self.assertEqual(len(d["hourly"]), 24)
        self.assertEqual(d["hourly"][0]["temp"], -1.0)
        self.assertEqual(len(d["daily"]), 3)
        self.assertEqual((d["daily"][0]["max"], d["daily"][0]["min"]), (1, -3))

    def test_widget_carte_lune(self):
        qml = open(os.path.join(os.path.dirname(__file__), "..", "widgets",
                                "Sasquatch", "Widgets", "widgets",
                                "WeatherWidget.qml"), encoding="utf-8").read()
        for needle in ("ゆき", "きょう", "あす", "あさって", "function moon",
                       "component Curve", "root.hourly"):
            self.assertIn(needle, qml)
        self.assertNotIn("Timer", qml)  # aucun polling nouveau


if __name__ == "__main__":
    unittest.main()
