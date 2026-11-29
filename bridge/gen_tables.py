# -*- coding: utf-8 -*-
"""Generate bridge tables for nova_lm on a full-pinyin rime schema.

Nova (and its GPT-2 filter) speaks 自然码 double pinyin: every syllable is 2 letters.
We take the 自然码 table, verify every produced code against Nova's own charmap.tsv,
and emit:

  out\pinyin.tsv   syllable \t code(2 letters) \t frequency
  out\report.txt   diagnostics
"""
import io, os, collections

RIME = r"C:\Users\SeanWang\AppData\Roaming\Rime"
NOVA = r"D:\VibeCoding\nova-port\x\data"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")
os.makedirs(OUT, exist_ok=True)

# ---------------------------------------------------------------- 自然码 table
INITIALS = [("zh", "v"), ("ch", "i"), ("sh", "u")]
SIMPLE_INITIALS = set("bpmfdtnlgkhjqxrzcsyw")

# final -> key, for syllables that have an initial
FINALS = {
    "a": "a", "o": "o", "e": "e",
    "ai": "l", "ei": "z", "ao": "k", "ou": "b",
    "an": "j", "en": "f", "ang": "h", "eng": "g", "er": "r",
    "i": "i", "ia": "w", "ie": "x", "iao": "c", "iu": "q",
    "ian": "m", "in": "n", "iang": "d", "ing": "y", "iong": "s",
    "u": "u", "ua": "w", "uo": "o", "uai": "y", "ui": "v",
    "uan": "r", "un": "p", "uang": "d", "ong": "s",
    "v": "v", "ve": "t", "ue": "t", "van": "r", "vn": "p",
}
# zero-initial spellings use a doubled / special first letter
ZERO = {
    "a": "aa", "ai": "ai", "an": "an", "ang": "ah", "ao": "ao",
    "e": "ee", "ei": "ei", "en": "en", "eng": "eg", "er": "er",
    "o": "oo", "ou": "ou", "yo": "yo",
}

def split_syllable(s):
    """s -> (initial, final) with ü written as v."""
    if s in ZERO:
        return None, s
    for ini, _ in INITIALS:
        if s.startswith(ini) and len(s) > len(ini):
            return ini, s[len(ini):]
    if s[0] in SIMPLE_INITIALS:
        return s[0], s[1:]
    return None, s

def code_variants(s):
    """All plausible 自然码 codes for a syllable (u/v spellings differ by convention)."""
    ini, fin = split_syllable(s)
    out = []
    if ini is None:
        z = ZERO.get(s)
        if z:
            out.append(z)
        # ü spellings of zero-initial syllables: yu, yue, yuan, yun, yv...
        for form in {s, s.replace("u", "v", 1), s.replace("ue", "ve", 1) if "ue" in s else s}:
            if form in ZERO:
                out.append(ZERO[form])
        return out
    ikey = dict(INITIALS).get(ini, ini)
    fins = [fin]
    # rime spells ü as v after n/l and as u after j/q/x/y
    if ini in ("j", "q", "x", "y"):
        fins += [fin.replace("u", "v", 1)] if "u" in fin else []
        if fin in ("u", "ue", "uan", "un"):
            fins += [{"u": "v", "ue": "ve", "uan": "van", "un": "vn"}[fin]]
    if ini in ("n", "l"):
        fins += [fin.replace("v", "u", 1)] if "v" in fin else []
    if fin == "ui":  # 自然码 uses v for ui too
        pass
    for f in fins:
        k = FINALS.get(f)
        if k:
            out.append(ikey + k)
    return out

# ---------------------------------------------------------------- dictionaries
def read_entries(path):
    with io.open(path, encoding="utf-8", errors="replace") as f:
        started = False
        for line in f:
            line = line.rstrip("\n").rstrip("\r")
            if not line or line.startswith("#"):
                continue
            if line.startswith("---"):
                started = True
                continue
            if not started:
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            yield parts

char_readings = collections.OrderedDict()  # char -> {syllable: weight}
for parts in read_entries(os.path.join(RIME, "cn_dicts", "8105.dict.yaml")):
    text, code = parts[0], parts[1].strip()
    w = int(parts[2]) if len(parts) > 2 and parts[2].strip().isdigit() else 1
    toks = code.split()
    if len(toks) != 1:
        continue
    for ch in text:
        d = char_readings.setdefault(ch, {})
        d[toks[0]] = max(d.get(toks[0], 0), w)

sylfreq = collections.Counter()
for ch, rd in char_readings.items():
    syl = max(rd.items(), key=lambda kv: kv[1])[0]
    sylfreq[syl] += max(rd.values())

for name in ["base", "ext", "others", "mydict", "wenxue", "sogouw_ext"]:
    p = os.path.join(RIME, "cn_dicts", name + ".dict.yaml")
    if not os.path.exists(p):
        continue
    for parts in read_entries(p):
        if len(parts) < 3:
            continue
        code = parts[1].strip()
        if not code or " " not in code:
            continue
        toks = code.split()
        if len(toks) != len(parts[0]):
            continue
        try:
            w = int(parts[2])
        except ValueError:
            w = 1
        for t in toks:
            sylfreq[t] += w

# ---------------------------------------------------------------- charmap
charmap = {}
with io.open(os.path.join(NOVA, "nova_lm", "charmap.tsv"), encoding="utf-8") as f:
    for line in f:
        line = line.rstrip("\n")
        if "\t" not in line:
            continue
        code, chars = line.split("\t", 1)
        if len(code) == 2:
            charmap[code] = chars

def is_syllable(s):
    return s.isascii() and s.isalpha() and s == s.lower() and 1 <= len(s) <= 6

syllables = sorted({s for s in sylfreq if is_syllable(s)} |
                   {s for rd in char_readings.values() for s in rd if is_syllable(s)})

mapping = {}
notes = []
for syl in syllables:
    variants = code_variants(syl)
    code = None
    for v in variants:
        if v in charmap:
            code = v
            break
    if code is None:
        notes.append((syl, "no code", variants))
        continue
    mapping[syl] = code

# verify: do the chars whose *primary* reading is this syllable live under that code?
verify_fail = []
for syl, code in mapping.items():
    chars = [c for c, rd in char_readings.items()
             if rd and max(rd.items(), key=lambda kv: kv[1])[0] == syl]
    if not chars:
        continue
    hit = sum(1 for c in chars if c in charmap.get(code, ""))
    if hit / len(chars) < 0.8 and len(chars) >= 3:
        verify_fail.append((syl, code, hit, len(chars)))

# uniqueness: two syllables mapped to the same code
rev = collections.defaultdict(list)
for syl, code in mapping.items():
    rev[code].append(syl)
dups = {c: v for c, v in rev.items() if len(v) > 1}

with io.open(os.path.join(OUT, "pinyin.tsv"), "w", encoding="utf-8", newline="\n") as f:
    for syl in sorted(mapping):
        f.write("%s\t%s\t%d\n" % (syl, mapping[syl], sylfreq.get(syl, 0)))

with io.open(os.path.join(OUT, "report.txt"), "w", encoding="utf-8", newline="\n") as f:
    f.write("charmap codes: %d\n" % len(charmap))
    f.write("syllables: %d, mapped: %d, unmapped: %d\n" %
            (len(syllables), len(mapping), len(syllables) - len(mapping)))
    f.write("\nunmapped:\n")
    for n in notes:
        f.write("  %s variants=%s\n" % (n[0], n[2]))
    f.write("\nlow hit ratio (primary reading chars not under the code):\n")
    for v in verify_fail:
        f.write("  %s -> %s hit %d/%d\n" % v)
    f.write("\nduplicate codes:\n")
    for c, v in dups.items():
        f.write("  %s <- %s\n" % (c, v))
    f.write("\nsamples:\n")
    for s in ["ni","hao","de","shi","zhang","xian","xiang","nv","lve","ang","er","an","ou",
              "zhuang","weng","yu","yue","yuan","jun","qu","xu","ju","chi","zhi","ri","yo","o","e","a"]:
        f.write("  %-8s -> %-3s freq=%d\n" % (s, mapping.get(s, "-"), sylfreq.get(s, 0)))

# ---------------------------------------------------------------- lua module
out_lua = os.path.join(RIME, "lua", "nova_bridge_table.lua")
with io.open(out_lua, "w", encoding="utf-8", newline="\n") as f:
    f.write("-- generated by nova-port/bridge/gen_tables.py -- do not edit by hand\n")
    f.write("-- syllable -> 自然码 2-letter code (verified against Nova charmap.tsv)\n")
    f.write("local code = {\n")
    for syl in sorted(mapping):
        f.write('  ["%s"]="%s",\n' % (syl, mapping[syl]))
    f.write("}\n\nlocal freq = {\n")
    for syl in sorted(mapping):
        f.write('  ["%s"]=%d,\n' % (syl, sylfreq.get(syl, 0)))
    f.write("}\n\n-- char -> 自然码 code（按主读音；引擎已经定好的句子反查音节用）\n")
    f.write("local char = {\n")
    for ch in sorted(char_readings):
        rd = char_readings[ch]
        if not rd:
            continue
        syl = max(rd.items(), key=lambda kv: kv[1])[0]
        c = mapping.get(syl)
        if c:
            f.write('  ["%s"]="%s",\n' % (ch, c))
    f.write("}\n\nreturn { code = code, freq = freq, char = char }\n")

print("done mapped", len(mapping), "of", len(syllables))
print("lua ->", out_lua)
