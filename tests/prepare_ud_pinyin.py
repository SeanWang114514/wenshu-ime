"""Freeze reproducible UD GSDSimp pinyin evaluation inputs without consulting an IME."""
from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import time
import unicodedata
import urllib.request

COMMIT = "7b61ed473f963e911788efdf1f478154bc1053e4"
BASE = f"https://raw.githubusercontent.com/UniversalDependencies/UD_Chinese-GSDSimp/{COMMIT}"
FILES = ("README.md", "LICENSE.txt", "zh_gsdsimp-ud-dev.conllu", "zh_gsdsimp-ud-test.conllu")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def normalize(value):
    value = value.lower().replace("ü", "v")
    decomposed = unicodedata.normalize("NFD", value)
    result = []
    for char in decomposed:
        if unicodedata.combining(char):
            if char == "\u0308" and result and result[-1] == "u":
                result[-1] = "v"
        elif char not in "'’ ":
            result.append(char)
    return "".join(result)


def han(text):
    return bool(text) and all("\u4e00" <= char <= "\u9fff" for char in text)


def parse(source):
    for block in source.strip().split("\n\n"):
        metadata, tokens = {}, []
        for line in block.splitlines():
            if line.startswith("# ") and " = " in line:
                key, value = line[2:].split(" = ", 1)
                metadata[key] = value
            elif line and not line.startswith("#"):
                fields = line.split("\t")
                if len(fields) != 10 or not fields[0].isdigit():
                    continue
                misc = dict(item.split("=", 1) for item in fields[9].split("|") if "=" in item)
                tokens.append({"id": fields[0], "text": fields[1], "upos": fields[3],
                               "translit": misc.get("Translit", "")})
        yield metadata, tokens


def token_reading(token):
    if not han(token["text"]):
        return None, "non_han"
    if not token["translit"]:
        return None, "missing_translit"
    spelling = normalize(token["translit"])
    if not re.fullmatch("[a-z]+", spelling):
        return None, "non_pinyin_translit"
    if len(spelling) > 60:
        return None, "long_spelling"
    return spelling, None


def swapped(spelling):
    middle = (len(spelling) - 1) // 2
    for offset in range(len(spelling) - 1):
        position = (middle + offset) % (len(spelling) - 1)
        if spelling[position] != spelling[position + 1]:
            return (spelling[:position] + spelling[position + 1] + spelling[position]
                    + spelling[position + 2:]), position
    return None, None


def convert(source, split, limit):
    stats, cases, exclusions, selected = Counter(), [], [], []
    for metadata, tokens in parse(source):
        stats["sentences"] += 1
        candidates = []
        for index, token in enumerate(tokens):
            spelling, reason = token_reading(token)
            if reason is None and not 2 <= len(token["text"]) <= 6:
                reason = "target_length"
            if reason:
                stats["token_excluded_" + reason] += 1
                exclusions.append({"sentence": metadata.get("sent_id"), "token": token["id"],
                                   "reason": reason})
            else:
                candidates.append((index, spelling))
        if not candidates:
            stats["sentence_no_eligible_target"] += 1
            continue
        if len(selected) >= limit:
            stats["eligible_sentence_after_cap"] += 1
            continue
        index, spelling = candidates[-1]
        token = tokens[index]
        context = []
        context_chars = 0
        for previous in reversed(tokens[:index]):
            reading, reason = token_reading(previous)
            if reason or previous["upos"] == "PUNCT":
                break
            if context_chars + len(previous["text"]) > 24 or len(context) >= 8:
                break
            context.append([reading, previous["text"]])
            context_chars += len(previous["text"])
        context.reverse()
        stats["selected"] += 1
        if not context:
            stats["selected_empty_context"] += 1
        typo, position = swapped(spelling)
        if not typo:
            raise ValueError(f"Cannot transpose {spelling!r}")
        original = {"sentence_id": metadata["sent_id"], "token_id": token["id"],
                    "translit": token["translit"], "upos": token["upos"],
                    "target": token["text"], "input": spelling,
                    "context_parts": context, "typo_input": typo, "swap_position": position}
        selected.append(original)
        for kind, use_context in (("normal", False), ("context", True),
                                  ("typo", False), ("typo_context", True)):
            cases.append({"id": f"{metadata['sent_id']}-{token['id']}-{kind}",
                          "input": typo if kind.startswith("typo") else spelling,
                          "target": token["text"], "context_parts": context if use_context else [],
                          "stratum": kind, "source_sentence": metadata["sent_id"],
                          "source_token": token["id"], "source_translit": token["translit"],
                          "source_upos": token["upos"], "expected_input": spelling})
    payload = {"name": f"ud_gsdsimp_{split}", "source_commit": COMMIT,
               "description": "External wiki words; source Translit normalized; synthetic swaps separately tagged.",
               "cases": cases}
    return payload, selected, dict(stats), exclusions


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    destination = args.out.resolve()
    if (destination / "manifest.json").exists():
        raise FileExistsError("Frozen manifest already exists; choose a new directory")
    destination.mkdir(parents=True, exist_ok=True)
    raw = destination / "source"
    raw.mkdir(exist_ok=True)
    manifest = {"date": datetime.now(timezone.utc).isoformat(), "commit": COMMIT,
                "source": "https://github.com/UniversalDependencies/UD_Chinese-GSDSimp",
                "license": "CC BY-SA 4.0; see source LICENSE.txt and README.md",
                "files": {}, "selection": {"dev_limit": 100, "test_limit": 200,
                    "target": "last eligible 2-6 Han token per sentence, source order",
                    "context": "contiguous left tokens, punctuation/non-Han/invalid boundary, max24 chars/8 tokens",
                    "typo": "one deterministic middle-first unequal adjacent swap; synthetic, not gold user typo",
                    "filtering": "format only, no engine-dependent exclusions"}, "datasets": {}}
    for name in FILES:
        url = f"{BASE}/{name}"
        for attempt in range(4):
            try:
                request = urllib.request.Request(url, headers={"User-Agent": "Wenshu-IME-evaluation"})
                with urllib.request.urlopen(request, timeout=45) as response:
                    data = response.read()
                break
            except Exception:
                if attempt == 3:
                    raise
                time.sleep(attempt + 1)
        (raw / name).write_bytes(data)
        manifest["files"][name] = {"url": url, "bytes": len(data), "sha256": digest(data)}
        print(name, len(data), digest(data), flush=True)
    for split, limit in (("dev", 100), ("test", 200)):
        source = (raw / f"zh_gsdsimp-ud-{split}.conllu").read_text(encoding="utf-8")
        dataset, selected, stats, exclusions = convert(source, split, limit)
        path = destination / f"{split}.json"
        write_json(path, dataset)
        write_json(destination / f"{split}-selection.json", selected)
        write_json(destination / f"{split}-exclusions.json", exclusions)
        manifest["datasets"][split] = {"sha256": digest(path.read_bytes()), "stats": stats,
                                       "cases": len(dataset["cases"])}
        print(split, stats, flush=True)
    manifest["script_sha256"] = digest(Path(__file__).read_bytes())
    write_json(destination / "manifest.json", manifest)


if __name__ == "__main__":
    main()
