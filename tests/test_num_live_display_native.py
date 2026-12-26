"""Compile and exercise the actual native display parser (no IME/model copies)."""
import os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

source = Path(sys.argv[1]).read_text(encoding="utf-8-sig")
match = re.search(r"inline bool _NumLiveDisplay[(].*?\n[}]", source, re.S)
assert match, "native display parser missing"
compiler = shutil.which("g++") or "C:/msys64/mingw64/bin/g++.exe"
checks = [
    (None, None), ("plain", None), ("\x1fNL1:11:13122500717", "13122500717"),
    ("\x1fNL1:11:13122500717 · 31%", "13122500717"),
    ("\x1fNL1:6:张三 · 12%", "张三"),
    ("\x1fNL1:0:", None), ("\x1fNL1::abc", None),
    ("\x1fNL1:9:short", None), ("\x1fNL1:-1:x", None),
    ("\x1fNL1:9999999999999999999999999999999:x", None),
]
for value in ("1314", "张三丰", "a · % █ \\ : \x1fNL1:word"):
    checks.append(("\x1fNL1:%d:%s · 31%%" % (len(value.encode()), value), value))
def literal(value):
    if value is None: return "nullptr"
    return '"' + "".join("\\%03o" % b for b in value.encode()) + '"'
program = ["#include <string>", "#include <cassert>", match.group(), "int main() {"]
for i, (value, want) in enumerate(checks):
    program.append("{ std::string got; bool ok = _NumLiveDisplay(%s, &got); assert(ok == %s); %s }" % (
        literal(value), "true" if want is not None else "false",
        "assert(got == %s);" % literal(want) if want is not None else ""))
program.append("}")
with tempfile.TemporaryDirectory(prefix="wenshu_native_display_") as temp:
    path = Path(temp)
    (path / "check.cpp").write_text("\n".join(program), encoding="utf-8")
    subprocess.run([compiler, "-std=c++17", "-static", str(path / "check.cpp"), "-o", str(path / "check.exe")], check=True)
    subprocess.run([str(path / "check.exe")], check=True)
print("PASS: actual C++ display parser, %d cases" % len(checks))