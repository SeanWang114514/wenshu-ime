"""Generate coherent sentence repicking from the pinned active-memory native source."""
from __future__ import annotations

import argparse
import hashlib
import shutil
from pathlib import Path

NATIVE_SHA256 = "f0eb53d24b219ceebfa2962ee1af0e68d5441b549d3649b12ab7f3f6179fc667"
HEADER_SHA256 = "8eba52bc073c6209f3723d95348efad7efef5f4da21dd2d469d71992dfb420c8"

INSERT = '''    if (repick_ && keys.size() >= 3 && typo_lines.empty()) {
      for (auto &blk : blocks) {
        if (blk.chosen) continue;
        if (blk.de) retext(blk, top.substr(blk.a, blk.b - blk.a));
        assess(blk);
      }
      const u32string selected = joint_sentence(top, scored, [&](const u32string &candidate) {
        for (size_t index = 0; index < keys.size(); ++index) {
          if (fixed[index].first) {
            if (candidate[index] != fixed[index].second) return false;
          } else {
            auto allowed = m.allowed.find(keys[index].substr(0, 2));
            if (allowed == m.allowed.end() ||
                !std::any_of(allowed->second.begin(), allowed->second.end(),
                             [&](const auto &value) { return value.second == candidate[index]; })) return false;
          }
          if (candidate[index] != top[index] &&
              norm(u32string(1, candidate[index])) == norm(u32string(1, top[index]))) return false;
        }
        for (const auto &blk : blocks) {
          if (candidate.compare(blk.a, blk.b - blk.a, top, blk.a, blk.b - blk.a) == 0) continue;
          if (blk.chosen || blk.aux || blk.abbr || blk.focus || blk.de ||
              (blk.frozen && !repick_frozen_) || blk.conf >= repick_tau_) return false;
        }
        return true;
      });
      for (auto &blk : blocks) {
        const u32string previous = top.substr(blk.a, blk.b - blk.a);
        const u32string replacement = selected.substr(blk.a, blk.b - blk.a);
        if (previous == replacement) continue;
        top.replace(blk.a, blk.b - blk.a, replacement);
        retext(blk, replacement);
        assess(blk);
        blk.alt = previous;
        blk.swapped = true;
        swaps_++;
      }
    } else {
'''


def patch(source):
    source = source.replace('#include "tree_lm.h"', '#include "tree_lm.h"\n#include "sentence_repick.h"', 1)
    start = source.index("    for (auto &blk : blocks) {\n      if (blk.chosen) continue;\n      if (blk.de) retext", source.index("auto assess ="))
    end = source.index("    if (repick_) resegment", start)
    original = source[start:end]
    return source[:start] + INSERT + original + "    }\n" + source[end:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.exists() or args.source.resolve() == args.output.resolve():
        raise ValueError("Output must be a new directory")
    for name, expected in (("nova_lm.cc", NATIVE_SHA256), ("tree_lm.h", HEADER_SHA256)):
        if hashlib.sha256((args.source / name).read_bytes()).hexdigest() != expected:
            raise ValueError(f"Pinned source mismatch: {name}")
    result = patch((args.source / "nova_lm.cc").read_text(encoding="utf-8"))
    args.output.mkdir(parents=True)
    (args.output / "nova_lm.cc").write_text(result, encoding="utf-8", newline="\n")
    shutil.copy2(args.source / "tree_lm.h", args.output / "tree_lm.h")
    shutil.copy2(Path(__file__).resolve().parents[1] / "native" / "sentence_repick.h", args.output)
    for name in ("nova_lm.cc", "tree_lm.h", "sentence_repick.h"):
        print(name, hashlib.sha256((args.output / name).read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
