import sys
import tempfile
import unittest

from pathlib import Path

sys.path.insert(
    0,
    str(Path(__file__).resolve().parents[1] / "backend")
)

import engine


class EngineTest(unittest.TestCase):

    def setUp(self):

        self.tmp = tempfile.TemporaryDirectory()

        engine.DB = self.tmp.name + "/test.db"

        engine.init()

    def tearDown(self):

        self.tmp.cleanup()

    def proposal(self, key="p", **kwargs):

        d = dict(
            pid="alpha",
            symbol="DEMO:EQ",
            qty="1",
            scenario="normal",
            model="trend-v1",
            key=key
        )

        d.update(kwargs)

        return engine.propose(**d)

    def test_approval_idempotence(self):

        self.assertEqual(
            self.proposal()["status"],
            "pending"
        )

        self.assertEqual(
            engine.decide("p", True)["status"],
            "filled"
        )

        self.assertTrue(
            self.proposal()["duplicate"]
        )

        self.assertEqual(
            engine.state()["positions"][0]["qty"],
            "1"
        )

    def test_veto(self):

        cases = [
            ("stale", {"scenario": "stale"}),
            ("challenger", {"model": "challenger-v1"}),
            ("cap", {"qty": "11"}),
            ("bear", {"symbol": "DEMO:FX"})
        ]

        for key, kwargs in cases:

            self.assertEqual(
                self.proposal(key, **kwargs)["status"],
                "vetoed"
            )

        self.assertEqual(
            engine.state()["positions"],
            []
        )

    def test_revision(self):

        self.proposal()

        engine.configure(
            "alpha", "autonomous", "10", False
        )

        self.assertEqual(
            engine.decide("p", True)["status"],
            "vetoed"
        )

    def test_auto_pause(self):

        engine.configure(
            "alpha", "autonomous", "10", False
        )

        self.assertEqual(
            self.proposal()["status"],
            "filled"
        )

        engine.configure(
            "alpha", "autonomous", "10", True
        )

        self.assertEqual(
            self.proposal("paused")["status"],
            "vetoed"
        )


if __name__ == "__main__":

    unittest.main()
