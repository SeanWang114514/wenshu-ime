"""Protocol tests for public-corpus preparation, batch validation and denominator accounting."""
import json
from pathlib import Path
import tempfile
import unittest

from bench_ud_pinyin import PartError, summarize, validate_part
from prepare_ud_pinyin import convert, normalize, swapped, token_reading


class ProtocolTests(unittest.TestCase):
    def test_source_transliteration_normalization(self):
        self.assertEqual(normalize("lǜ"), "lv")
        self.assertEqual(normalize("nǚ"), "nv")
        self.assertEqual(normalize("rán'ér"), "raner")
        self.assertEqual(normalize("挪wēi"), "挪wei")
        self.assertEqual(token_reading({"text": "挪威", "translit": "挪wēi"}),
                         (None, "non_pinyin_translit"))

    def test_swap_has_one_adjacent_transposition(self):
        for spelling in ("jiantieban", "shurufa", "an", "wenjian"):
            result, position = swapped(spelling)
            self.assertNotEqual(spelling, result)
            self.assertEqual(result[:position], spelling[:position])
            self.assertEqual(result[position:position + 2], spelling[position:position + 2][::-1])
            self.assertEqual(result[position + 2:], spelling[position + 2:])

    def test_fixed_selection_and_punctuation_boundary(self):
        source = """# sent_id = dev-s1
1	此前	_	NOUN	_	_	0	root	_	Translit=cǐqián
2	，	_	PUNCT	_	_	0	punct	_	Translit=,
3	讨论	_	VERB	_	_	0	root	_	Translit=tǎolùn
4	问题	_	NOUN	_	_	0	obj	_	Translit=wèntí
"""
        dataset, selected, stats, exclusions = convert(source, "dev", 1)
        self.assertEqual(stats["selected"], 1)
        self.assertEqual(selected[0]["target"], "问题")
        self.assertEqual(selected[0]["context_parts"], [["taolun", "讨论"]])
        self.assertEqual(len(dataset["cases"]), 4)
        self.assertEqual(dataset["cases"][0]["context_parts"], [])
        self.assertEqual(dataset["cases"][1]["context_parts"], [["taolun", "讨论"]])
        self.assertTrue(any(row["reason"] == "non_han" for row in exclusions))

    def test_setup_failure_does_not_disappear_from_denominator(self):
        rows = [{"phase": "context", "error": "missing context", "complete_correct": False},
                {"phase": "done", "candidates": [], "complete_correct": True, "rank": 1,
                 "input_ms": 12, "key_times_ms": [3, 9]},
                {"phase": "done", "candidates": [], "complete_correct": False, "rank": 1,
                 "partial_selection": True, "input_ms": 8, "key_times_ms": [8]}]
        summary = summarize(rows)
        self.assertEqual(summary["total"], 3)
        self.assertEqual(summary["evaluated"], 2)
        self.assertEqual(summary["setup_failures"], 1)
        self.assertAlmostEqual(summary["complete_rate_all"], 1 / 3)
        self.assertEqual(summary["complete_rate_evaluated"], .5)
        self.assertEqual(summary["partial_selection"], 1)
        self.assertEqual(summary["key_ms"]["p99"], 9)


class PartValidationTests(unittest.TestCase):
    IDENTITY = {"dataset_sha256": "d" * 64, "dll_sha256": "e" * 64, "gpt2_sha256": "f" * 64,
                "variant": "full", "lua_sha256": {"a.lua": "1" * 64}}

    def setUp(self):
        self.dataset = {"cases": [{"id": f"c-{i}"} for i in range(3)]}
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / "part.jsonl"

    def write_part(self, records):
        self.path.write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in records) + "\n",
                             encoding="utf-8")

    def valid_records(self, start=0, end=3):
        records = [{"kind": "meta", "identity": self.IDENTITY, "batch_start": start, "batch_end": end}]
        for i in range(start, end):
            records.append({"kind": "case", "index": i, "row": {"id": f"c-{i}", "variant": "full"}})
        records.append({"kind": "end", "complete": True, "count": end - start})
        return records

    def test_valid_part_returns_rows_in_order(self):
        self.write_part(self.valid_records())
        rows = validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)
        self.assertEqual([row["id"] for row in rows], ["c-0", "c-1", "c-2"])

    def test_truncated_part_rejected(self):
        self.write_part(self.valid_records()[:-1])
        with self.assertRaises(PartError):
            validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)

    def test_identity_mismatch_rejected(self):
        records = self.valid_records()
        records[0]["identity"] = dict(self.IDENTITY, dll_sha256="0" * 64)
        self.write_part(records)
        with self.assertRaises(PartError):
            validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)

    def test_order_and_id_mismatch_rejected(self):
        records = self.valid_records()
        records[1], records[2] = records[2], records[1]
        self.write_part(records)
        with self.assertRaises(PartError):
            validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)
        records = self.valid_records()
        records[2]["row"]["id"] = "wrong"
        self.write_part(records)
        with self.assertRaises(PartError):
            validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)

    def test_variant_mismatch_rejected(self):
        records = self.valid_records()
        records[1]["row"]["variant"] = "baseline"
        self.write_part(records)
        with self.assertRaises(PartError):
            validate_part(self.path, self.dataset, 0, 3, self.IDENTITY)


if __name__ == "__main__":
    unittest.main()
