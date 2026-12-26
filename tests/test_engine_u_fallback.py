"""Real Rime regression; pass rime.dll and an isolated profile copy, never live data."""
import ctypes
import os
from pathlib import Path
import sys

from test_engine_context import Engine, Context


def main():
    dll, profile = sys.argv[1:3]
    live = Path(os.environ['APPDATA']) / 'Wenshu'
    if Path(profile).resolve() == live.resolve():
        raise RuntimeError('REFUSING live user profile')
    eng = Engine(dll, profile)

    def state(label):
        ctx = Context()
        ctx.data_size = ctypes.sizeof(Context) - 4
        ok = eng.fn('get_context', ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(
            eng.sid, ctypes.byref(ctx))
        try:
            assert ok
            preedit = (ctx.composition.preedit or b'').decode('utf-8')
        finally:
            eng.fn('free_context', ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(ctx))
        cands, commit = eng.candidates(), eng.take_commit()
        print(label, 'preedit=', repr(preedit), 'candidates=', cands[:6], 'commit=', repr(commit))
        assert commit == '', 'unexpected automatic commit'
        return preedit, cands

    def clear():
        eng.fn('clear_composition', None, [ctypes.c_uint64])(eng.sid)

    def key(code):
        eng.fn('process_key', ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])(
            eng.sid, code, 0)

    try:
        eng.open()
        eng.fn('set_option', None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
            eng.sid, b'ascii_mode', 0)
        eng.keys('ui')
        assert state('ui')[1] == ['ui']
        assert eng.select(0)
        assert eng.take_commit() == 'ui', 'fallback must commit only after explicit selection'
        clear()
        eng.keys('ui')
        eng.keys('x')
        assert state('continue uix')[1] == ['uix']
        key(0xff08)  # BackSpace
        assert state('backspace to ui')[1] == ['ui']
        key(0xff08)
        assert state('backspace to u')[1] != ['u']
        clear()

        # An empty prefix must still be editable into a real radical code.
        eng.keys('uh')
        state('uh')
        eng.keys('eng')
        assert state('uh -> uheng')[1][0] == '一'
        key(0xff08)
        state('backspace from uheng')
        clear()
        eng.keys('unvzi')
        assert '好' in state('unvzi')[1]
        clear()
        eng.keys('nihao')
        assert state('normal pinyin')[1]
        clear()
        eng.keys('v')
        assert state('v menu')[1]
        clear()
        eng.keys('ui')
        key(0xff1b)  # Escape
        assert state('escape')[1] == []
    finally:
        eng.finish()
    print('engine u_fallback: PASS')


if __name__ == '__main__':
    main()
