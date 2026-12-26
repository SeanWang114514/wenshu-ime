"""Compile the real TSF candidate entry points with a deterministic UI double."""
import re, shutil, subprocess, sys, tempfile
from pathlib import Path

source = Path(sys.argv[1]).read_text(encoding="utf-8-sig")
show = re.search(r"STDMETHODIMP CCandidateList::Show[(]BOOL showCandidateWindow[)] [{].*?\n[}]", source, re.S)
update = re.search(r"void CCandidateList::UpdateUI[(]const Context& ctx, const Status& status[)] [{].*?\n[}]", source, re.S)
assert show and update, "TSF candidate entry points missing"
prefix = [
    "#include <cassert>", "#include <memory>",
    "using BOOL = int; constexpr int S_OK = 0; constexpr int TRUE = 1, FALSE = 0;",
    "#define STDMETHODIMP int",
    "struct Status { bool composing = false; };",
    "struct UIStyle { bool inline_preedit = false; unsigned client_caps = 0; };",
    "struct Context {};",
    "namespace weasel { constexpr unsigned INLINE_PREEDIT_CAPABLE = 1; }",
    "struct FakeUI {",
    "  UIStyle sty; Status state; bool shown = false, timer = false;",
    "  int showCount = 0, hideCount = 0, timeoutCount = 0;",
    "  UIStyle& style() { return sty; }",
    "  Status& status() { return state; }",
    "  bool IsCountingDown() const { return timer; }",
    "  void Show() { shown = true; ++showCount; }",
    "  void Hide() { shown = false; ++hideCount; }",
    "  void ShowWithTimeout(int) { ++timeoutCount; }",
    "  void Update(const Context&, const Status&) {}",
    "};",
    "class CCandidateList { public:",
    "  std::unique_ptr<FakeUI> _ui = std::make_unique<FakeUI>();",
    "  BOOL _pbShow = TRUE; UIStyle _style;",
    "  int _UpdateUIElement() { return 0; }",
    "  STDMETHODIMP Show(BOOL showCandidateWindow);",
    "  void UpdateUI(const Context& ctx, const Status& status);",
    "};",
]
checks = [
    "int main() { CCandidateList list; auto& ui = *list._ui; Context ctx; Status status;",
    "status.composing = true; list.UpdateUI(ctx, status);",
    'assert(ui.shown && ui.showCount == 1 && ui.hideCount == 0 && ui.timeoutCount == 0 && "composing shows the real candidate window");',
    "status.composing = false; list.UpdateUI(ctx, status);",
    'assert(!ui.shown && ui.timeoutCount == 0 && "non-composing updates never create a second timed mode tip");',
    "ui.timer = true; ui.shown = true; list.UpdateUI(ctx, status);",
    'assert(!ui.shown && ui.timeoutCount == 0 && "only the service owns the mode tip");',
    "list.Show(1);",
    'assert(ui.shown && ui.timeoutCount == 0 && "Show forwards the ordinary candidate request");',
    "list.Show(0);",
    'assert(!ui.shown && ui.timeoutCount == 0 && "Show(FALSE) hides candidates");',
    "}",
]
with tempfile.TemporaryDirectory(prefix="wenshu_tip_show_") as temp:
    path = Path(temp)
    (path / "check.cpp").write_text("\n".join(prefix + [show.group(), update.group()] + checks), encoding="utf-8")
    compiler = shutil.which("g++") or "C:/msys64/mingw64/bin/g++.exe"
    subprocess.run([compiler, "-std=c++17", "-static", str(path / "check.cpp"), "-o", str(path / "check.exe")], check=True)
    subprocess.run([str(path / "check.exe")], check=True)
print("PASS: actual TSF candidate entry points, one service mode tip only")
