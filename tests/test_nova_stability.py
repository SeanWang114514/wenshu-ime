"""Pure unit tests for the streamed stability probe's accounting."""
from collections import Counter
import json
from pathlib import Path
import tempfile
import unittest

from bench_nova_stability import fingerprint, key_summary
from summarize_nova_stability import series_stats, summarize


class StabilityProtocolTests(unittest.TestCase):
    def test_empty_latency(self):
        self.assertEqual(key_summary(Counter()), {"n": 0})

    def test_latency_uses_count_not_unique_values(self):
        result = key_summary(Counter({1: 97, 10: 2, 100: 1}))
        self.assertEqual(result["n"], 100)
        self.assertEqual(result["p50"], 1)
        self.assertEqual(result["p95"], 1)
        self.assertEqual(result["p99"], 10)
        self.assertEqual(result["max"], 100)
        self.assertAlmostEqual(result["mean"], 2.17)

    def test_trace_preserves_candidate_order(self):
        first = fingerprint("ge", ["个", "各"], "个", "", "一")
        second = fingerprint("ge", ["各", "个"], "个", "", "一")
        self.assertNotEqual(first, second)

    def test_trace_preserves_partial_commit_and_context(self):
        first = fingerprint("ge", ["个"], "个", "", "一")
        self.assertNotEqual(first, fingerprint("ge", ["个"], "", "ge", "一"))
        self.assertNotEqual(first, fingerprint("ge", ["个"], "个", "", ""))

    def test_growth_slope_uses_elapsed_minutes(self):
        stats = series_stats([(0, 10), (60, 12), (120, 14)])
        self.assertEqual(stats["slope_mib_per_minute"], 2)
        self.assertEqual(stats["median"], 12)

    def test_incomplete_run_not_scored(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "incomplete.jsonl"
            path.write_text(json.dumps({"kind": "start"}) + "\n" +
                            json.dumps({"kind": "end", "complete": False}) + "\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                summarize(path)

    def test_missing_cases_not_scored(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "missing.jsonl"
            path.write_text(json.dumps({"kind": "start"}) + "\n" +
                            json.dumps({"kind": "end", "complete": True,
                                        "summary": {"cases": 1}}) + "\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                summarize(path)


if __name__ == "__main__":
    unittest.main()
