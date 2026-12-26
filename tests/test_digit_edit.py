"""Digit editing regression: backspace keeps the favorite chain alive. Disposable profile only."""
import ctypes as c, sys, os, shutil, tempfile
from pathlib import Path
from test_engine_context import Engine
live = Path(os.environ['APPDATA']) / 'Wenshu'
tmp = Path(tempfile.mkdtemp(prefix='digit_edit_'))
prof = tmp / 'profile'
def copy_file(src, dst):
    if Path(src).suffix.lower() == '.gguf':
        os.link(src, dst)
        return dst
    return shutil.copy2(src, dst)
shutil.copytree(live, prof, ignore=shutil.ignore_patterns('*.userdb', '*.log'), copy_function=copy_file)
for name in ('num_live_proc.lua', 'num_live_trans.lua'):
    shutil.copy(Path(__file__).resolve().parents[1] / 'rime-sandbox/lua' / name, prof / 'lua' / name)
e = Engine('C:/Program Files/Wenshu/rime.dll', str(prof)); e.open()
key = e.fn('process_key', c.c_int, [c.c_uint64, c.c_int, c.c_int])
BS = 0xff08
def tap(k):
    key(e.sid, k, 0); key(e.sid, k, 1 << 30)
    e.take_commit(); return e.candidates()
def prop(k):
    b = c.create_string_buffer(64); e.fn('get_property', c.c_int, [c.c_uint64, c.c_char_p, c.c_char_p, c.c_size_t])(e.sid, k, b, 64); return b.value
fails = []
try:
    for ch in '12': tap(ord(ch))
    key(e.sid, BS, 0); key(e.sid, BS, 1 << 30)
    print('after BS buf', prop(b'num_live_buf'))
    if prop(b'num_live_buf') != b'1': fails.append('backspace dropped buffer: %r' % prop(b'num_live_buf'))
    for ch in '31': last = tap(ord(ch))
    print('12 BS 31 ->', len(last), last[:3], 'buf', prop(b'num_live_buf'))
    if len(last) < 1: fails.append('no favorites after 12 BS 31')
    fav = last[0] if last else ''
    key(e.sid, 0x20, 0); key(e.sid, 0x20, 1 << 30)
    got = e.take_commit()
    print('space ends digits ->', repr(got))
    if got: fails.append('space unexpectedly expanded favorite: %r' % got)
    e.keys(chr(27))
    # Native candidate-index selection (the click path) must commit the same suffix.
    for ch in '131': tap(ord(ch))
    click_list = e.candidates()
    if not click_list or not e.select(0):
        fails.append('direct candidate selection unavailable: %r' % click_list[:3])
    else:
        click_commit = e.take_commit()
        print('click select ->', repr(click_commit))
        if click_commit != click_list[0] or click_commit.startswith('131'):
            fails.append('click selection repeated prefix: %r' % click_commit)
    e.keys(chr(27))
    # backspace while the favorite popup is open must keep showing favorites
    for ch in '1312': last = tap(ord(ch))
    key(e.sid, BS, 0); key(e.sid, BS, 1 << 30)
    print('1315 BS ->', len(e.candidates()), e.candidates()[:2], 'buf', prop(b'num_live_buf'))
    if len(e.candidates()) < 1 or prop(b'num_live_buf') != b'131': fails.append('favorites vanish after backspace on popup')
    e.keys(chr(27))
    for ch in '777': tap(ord(ch))
    key(e.sid, BS, 0); key(e.sid, BS, 1 << 30)
    print('777 BS buf', prop(b'num_live_buf'))
    if len(e.candidates()) != 0: fails.append('unexpected favorites for 77')
finally:
    e.finish()
    shutil.rmtree(tmp)
print('FAILS', fails) if fails else print('PASS digit edit')
sys.exit(1 if fails else 0)
