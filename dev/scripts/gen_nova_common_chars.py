from pathlib import Path
import sys
sys.stdout.reconfigure(encoding="utf-8")
ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "rime-sandbox" / "cn_dicts" / "base.dict.yaml"
DST = ROOT / "rime-sandbox" / "lua" / "nova_common_chars.lua"
chars = set()
for line in SRC.read_text(encoding="utf-8").splitlines():
    if not line or line[0] == "#" or line.startswith("..."):
        continue
    word = line.split("\t")[0]
    for ch in word:
        cp = ord(ch)
        if 0x4E00 <= cp <= 0x9FFF or 0x3400 <= cp <= 0x4DBF:
            chars.add(ch)
chunks = []
srt = sorted(chars)
for i in range(0, len(srt), 100):
    chunks.append("".join(srt[i:i+100]))
lines = []
lines.append("-- nova_common_chars.lua  常用字集合（由 dev/scripts/gen_nova_common_chars.py 从 cn_dicts/base.dict.yaml 生成）")
lines.append("-- 用途：nova_weight 判定 GPT-2 改写是否用了词典外的冷僻「幻觉字」。重新生成请跑生成脚本，不要手改。")
lines.append("local SET = {}")
for c in chunks:
    lines.append('for ch in ("' + c + '"):gmatch("[\\228-\\233][\\128-\\191]*") do SET[ch] = true end')
lines.append("return SET")
DST.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("chars=" + str(len(chars)) + " size=" + str(DST.stat().st_size))
print("has 茤: " + str("茤" in chars) + "  has 气: " + str("气" in chars) + "  has 哥: " + str("哥" in chars))