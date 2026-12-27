# -*- coding: utf-8 -*-
"""端到端验证：真实 rime.dll + 线上构建配置下，上文「一」能否把 ge 的首候选变成「个」。

用法：
  python tests/test_engine_context.py --prepare            # 把 %APPDATA%\\Wenshu 复制到 ASCII 临时目录
  python tests/test_engine_context.py <rime.dll> <data_dir>

data_dir 必须是副本：测试会写入 userdb，绝不能指向真实用户目录。
"""
import ctypes, os, shutil, sys, tempfile, time

NAMES = ('setup set_notification_handler initialize finalize start_maintenance is_maintenance_mode '
         'join_maintenance_thread deployer_initialize prebuild deploy deploy_schema deploy_config_file '
         'sync_user_data create_session find_session destroy_session cleanup_stale_sessions '
         'cleanup_all_sessions process_key commit_composition clear_composition get_commit free_commit '
         'get_context free_context get_status free_status set_option get_option set_property get_property '
         'get_schema_list free_schema_list get_current_schema select_schema schema_open config_open '
         'config_close config_get_bool config_get_int config_get_double config_get_string config_get_cstring '
         'config_update_signature config_begin_map config_next config_end simulate_key_sequence register_module '
         'find_module run_task get_shared_data_dir get_user_data_dir get_sync_dir get_user_id '
         'get_user_data_sync_dir config_init config_load_string config_set_bool config_set_int '
         'config_set_double config_set_string config_get_item config_set_item config_clear config_create_list '
         'config_create_map config_list_size config_begin_list get_input get_caret_pos select_candidate '
         'get_version set_caret_pos select_candidate_on_current_page candidate_list_begin candidate_list_next '
         'candidate_list_end user_config_open candidate_list_from_index get_prebuilt_data_dir get_staging_dir '
         'commit_proto context_proto status_proto get_state_label delete_candidate '
         'delete_candidate_on_current_page get_state_label_abbreviated set_input get_shared_data_dir_s '
         'get_user_data_dir_s get_prebuilt_data_dir_s get_staging_dir_s get_sync_dir_s highlight_candidate '
         'highlight_candidate_on_current_page change_page get_candidate_preview free_candidate_preview '
         'set_log_handler').split()


class Api(ctypes.Structure):
    _fields_ = [('data_size', ctypes.c_int), ('ptr', ctypes.c_void_p * len(NAMES))]


class Traits(ctypes.Structure):
    _fields_ = [('data_size', ctypes.c_int), ('shared_data_dir', ctypes.c_char_p),
                ('user_data_dir', ctypes.c_char_p), ('distribution_name', ctypes.c_char_p),
                ('distribution_code_name', ctypes.c_char_p), ('distribution_version', ctypes.c_char_p),
                ('app_name', ctypes.c_char_p), ('modules', ctypes.c_void_p),
                ('min_log_level', ctypes.c_int), ('log_dir', ctypes.c_char_p),
                ('prebuilt_data_dir', ctypes.c_char_p), ('staging_dir', ctypes.c_char_p)]


class Composition(ctypes.Structure):
    _fields_ = [('length', ctypes.c_int), ('cursor_pos', ctypes.c_int), ('sel_start', ctypes.c_int),
                ('sel_end', ctypes.c_int), ('preedit', ctypes.c_char_p)]


class Candidate(ctypes.Structure):
    _fields_ = [('text', ctypes.c_char_p), ('comment', ctypes.c_char_p), ('reserved', ctypes.c_void_p)]


class Menu(ctypes.Structure):
    _fields_ = [('page_size', ctypes.c_int), ('page_no', ctypes.c_int), ('is_last_page', ctypes.c_int),
                ('highlighted_candidate_index', ctypes.c_int), ('num_candidates', ctypes.c_int),
                ('candidates', ctypes.POINTER(Candidate)), ('select_keys', ctypes.c_char_p)]


class Context(ctypes.Structure):
    _fields_ = [('data_size', ctypes.c_int), ('composition', Composition), ('menu', Menu),
                ('commit_text_preview', ctypes.c_char_p), ('select_labels', ctypes.c_void_p)]


class Commit(ctypes.Structure):
    _fields_ = [('data_size', ctypes.c_int), ('text', ctypes.c_char_p)]


class Engine:
    def __init__(self, dll_path, data_dir):
        self.dll = ctypes.CDLL(dll_path)
        self.dll.rime_get_api.restype = ctypes.c_void_p
        api = ctypes.cast(self.dll.rime_get_api(), ctypes.POINTER(Api)).contents
        self.ptr = api.ptr
        root = os.path.abspath(data_dir)
        logs = os.path.join(root, 'probe-logs')
        os.makedirs(logs, exist_ok=True)
        t = Traits()
        t.data_size = ctypes.sizeof(Traits) - 4
        t.shared_data_dir = root.encode()
        t.user_data_dir = root.encode()
        t.distribution_name = b'Wenshu'
        t.distribution_code_name = b'wenshu'
        t.distribution_version = b'probe'
        t.app_name = b'rime.ctxprobe'
        t.min_log_level = 3
        t.log_dir = os.path.join(logs, 'rime').encode()
        t.prebuilt_data_dir = os.path.join(root, 'build').encode()
        t.staging_dir = os.path.join(root, 'build').encode()
        self.traits = t
        self.fn('setup', None, [ctypes.c_void_p])(ctypes.byref(t))
        self.fn('initialize', None, [ctypes.c_void_p])(ctypes.byref(t))
        self.sid = None

    def fn(self, name, restype, argtypes):
        f = ctypes.CFUNCTYPE(restype, *argtypes)(self.ptr[NAMES.index(name)])
        f.restype = restype
        f.argtypes = argtypes
        return f

    def open(self):
        create = self.fn('create_session', ctypes.c_uint64, [])
        select_schema = self.fn('select_schema', ctypes.c_int, [ctypes.c_uint64, ctypes.c_char_p])
        self.sid = create()
        if not select_schema(self.sid, b'rime_ice'):
            raise RuntimeError('select_schema rime_ice failed')
        time.sleep(0.3)
        return self.sid

    def close(self):
        if self.sid:
            self.fn('destroy_session', ctypes.c_int, [ctypes.c_uint64])(self.sid)
            self.sid = None

    def keys(self, seq):
        pk = self.fn('process_key', ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])
        for ch in seq:
            pk(self.sid, ord(ch), 0)

    def candidates(self):
        ctx = Context()
        ctx.data_size = ctypes.sizeof(Context) - 4
        ok = self.fn('get_context', ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(self.sid, ctypes.byref(ctx))
        out = []
        if ok and ctx.menu.candidates:
            for i in range(ctx.menu.num_candidates):
                out.append(ctx.menu.candidates[i].text.decode('utf-8', 'replace'))
        self.fn('free_context', ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(ctx))
        return out

    def context_text(self):
        return self.prop('nova_context/text')

    def prop(self, name):
        buf = ctypes.create_string_buffer(4096)
        get = self.fn('get_property', ctypes.c_int, [ctypes.c_uint64, ctypes.c_char_p,
                                                  ctypes.c_char_p, ctypes.c_size_t])
        if not get(self.sid, name.encode('utf-8'), buf, len(buf)):
            return ''
        return buf.value.decode('utf-8')

    def take_commit(self):
        cm = Commit()
        cm.data_size = ctypes.sizeof(Commit) - 4
        got = self.fn('get_commit', ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(self.sid, ctypes.byref(cm))
        text = cm.text.decode('utf-8', 'replace') if (got and cm.text) else ''
        if got:
            self.fn('free_commit', ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(cm))
        return text

    def select(self, index):
        return self.fn('select_candidate', ctypes.c_int, [ctypes.c_uint64, ctypes.c_size_t])(self.sid, index)

    def finish(self):
        self.close()
        self.fn('finalize', None, [])()


def prepare():
    src = os.path.join(os.environ.get('APPDATA', ''), 'Wenshu')
    dst = os.path.join(tempfile.gettempdir(), 'rime-engine-probe')
    if os.path.isdir(dst):
        shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns('rime_ice.userdb'))
    print('prepared', dst)
    return dst


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == '--prepare':
        prepare()
        return 0
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    dll_path, data_dir = sys.argv[1], os.path.abspath(sys.argv[2])
    live = os.path.join(os.environ.get('APPDATA', ''), 'Wenshu')
    if os.path.normcase(data_dir) == os.path.normcase(live):
        print('REFUSING: data_dir is the live user directory; pass a copy (--prepare).')
        return 2

    eng = Engine(dll_path, data_dir)
    failures = []

    # 1) 无上文：首选可以与带上文一致，直接检查历史是否泄漏。
    eng.open()
    eng.keys('ge')
    bare = eng.candidates()
    bare_context = eng.context_text()
    eng.close()
    if not bare:
        failures.append('no-context ge produced no candidates')
    elif bare_context != '-' or bare[0] != '个':
        failures.append('no-context ge: context=%r, first=%r (expected -, 个)' % (bare_context, bare[:3]))

    # 2) 上屏「一」后再输入 ge：首候选必须是「个」
    eng.open()
    eng.keys('yi')
    cands = eng.candidates()
    if '一' not in cands:
        failures.append('yi candidates missing 一: %r' % (cands[:6],))
    else:
        eng.select(cands.index('一'))
        committed = eng.take_commit()
        if committed != '一':
            failures.append('commit after select = %r (expected 一)' % (committed,))
        eng.keys('ge')
        after = eng.candidates()
        if eng.context_text() != '一':
            failures.append('ge did not receive the committed context 一')
        if not after or after[0] != '个':
            failures.append('with context 一: ge first=%r (expected 个)' % (after[:3],))
    eng.close()
    eng.finish()

    if failures:
        for f in failures:
            print('FAIL', f)
        return 1
    print('PASS: 无上文 ge -> %s ; 上文 一 + ge -> %s' % (bare[0], after[0]))
    return 0


if __name__ == '__main__':
    sys.exit(main())
