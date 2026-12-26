# -*- coding: utf-8 -*-
"""真实引擎回放：古诗词上文 -> 神经预测候选（水杉 ONNX 二代 + Nova GPT-2 融合）。
只在 %TEMP% 的副本上跑，不碰真实用户目录。
用法：python <this.py> <rime.dll> <probe_dir>
"""
import ctypes
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_engine_context import Engine  # noqa: E402


class ProbeEngine(Engine):
    def prop(self, name):
        buf = ctypes.create_string_buffer(16384)
        get = self.fn('get_property', ctypes.c_int, [ctypes.c_uint64, ctypes.c_char_p,
                                                      ctypes.c_char_p, ctypes.c_size_t])
        if not get(self.sid, name.encode(), buf, len(buf)):
            return ''
        return buf.value.decode('utf-8', 'replace')

    def cands_with_comments(self):
        ctx = __import__('test_engine_context').Context()
        ctx.data_size = ctypes.sizeof(ctx) - 4
        ok = self.fn('get_context', ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(self.sid, ctypes.byref(ctx))
        out = []
        if ok and ctx.menu.candidates:
            for i in range(ctx.menu.num_candidates):
                c = ctx.menu.candidates[i]
                out.append((c.text.decode('utf-8', 'replace') if c.text else '',
                            c.comment.decode('utf-8', 'replace') if c.comment else ''))
        self.fn('free_context', ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(ctx))
        return out


def run_case(eng, committed, pinyin, quiet=False):
    if committed:
        eng.keys(committed)
        c = eng.candidates()
        assert c, committed
        eng.select(0)
        assert eng.take_commit(), committed
    t0 = time.time()
    eng.keys(pinyin)
    cands = eng.cands_with_comments()
    ms = (time.time() - t0) * 1000
    info = {
        'pinyin': pinyin,
        'cands': cands[:6],
        'status': eng.prop('prediction/status'),
        'source': eng.prop('prediction/source'),
        'top': eng.prop('prediction/top'),
        'nova_text': eng.prop('prediction/nova_text'),
        'model': eng.prop('prediction/model'),
        'guard': eng.prop('prediction/guard_reverted'),
        'nova_status': eng.prop('nova_bridge/status'),
        'ms': round(ms, 1),
    }
    if not quiet:
        print('--- committed=%r pinyin=%s' % (committed, pinyin))
        for k, v in info.items():
            if k == 'cands':
                print('  cands =')
                for i, (t, cmt) in enumerate(v):
                    print('    %d. %s   [%s]' % (i, t, cmt))
            else:
                print('  %s = %r' % (k, v))
    return info


def main():
    dll, data = sys.argv[1], sys.argv[2]
    eng = ProbeEngine(dll, data)
    try:
        cases = [
            ('dongtian', 'huixiaxue'),
            ('women', 'yiqi'),
            ('zhongguo', 'liyou'),
            ('', 'dazi'),
            ('', 'weilai'),
            ('', 'nihao'),
        ]
        for committed, pinyin in cases:
            eng.open()
            eng.fn('set_option', None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(eng.sid, b'ascii_mode', 0)
            info = run_case(eng, committed, pinyin)
            assert info['cands'] and info['status'] in ('ok', 'no_candidates'), info
            assert info['top'] == info['cands'][0][0], info
            assert eng.prop('nova_lm_ready') == '1', 'GPT-2 not ready'
            eng.close()
        eng.finish()
    finally:
        try:
            eng.close()
        except Exception:
            pass

    print('\n=== probe-logs rime tail ===')
    rime_log = os.path.join(data, 'probe-logs', 'rime', 'rime.ctxprobe.WARNING')
    if os.path.exists(rime_log):
        print(open(rime_log, encoding='utf-8', errors='replace').read()[-3000:])
    else:
        print('(no rime log)')
    print('\n=== prediction log tail ===')
    plog = os.path.join(data, 'prediction.log')
    if os.path.exists(plog):
        print(open(plog, encoding='utf-8', errors='replace').read()[-3000:])
    else:
        print('(no prediction.log)')


if __name__ == '__main__':
    main()
