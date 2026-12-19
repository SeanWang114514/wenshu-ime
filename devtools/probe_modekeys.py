import ctypes as c, json, os, re, shutil, sys, tempfile, time
from pathlib import Path

class Traits(c.Structure):
    _fields_ = [('size', c.c_int), *[(n, c.c_char_p) for n in
                ('shared','user','name','code','version','app')],
                ('modules', c.c_void_p), ('level', c.c_int), ('log', c.c_char_p),
                ('prebuilt', c.c_char_p), ('staging', c.c_char_p)]

dll = Path(r'C:\Program Files\Wenshu\rime.dll')
src = Path(r'D:\VibeCoding\wenshu-ime\rime-sandbox')
lib = c.CDLL(str(dll))
def bind(name, res, *args):
    f = getattr(lib, 'Rime'+name); f.restype, f.argtypes = res, args; return f
Setup=bind('Setup',None,c.POINTER(Traits)); Dep=bind('DeployerInitialize',None,c.POINTER(Traits))
DC=bind('DeployConfigFile',c.c_int,c.c_char_p,c.c_char_p); DS=bind('DeploySchema',c.c_int,c.c_char_p)
Init=bind('Initialize',None,c.POINTER(Traits)); Fin=bind('Finalize',None)
Create=bind('CreateSession',c.c_size_t); Destroy=bind('DestroySession',c.c_int,c.c_size_t)
Sel=bind('SelectSchema',c.c_int,c.c_size_t,c.c_char_p); Cur=bind('GetCurrentSchema',c.c_int,c.c_size_t,c.c_char_p,c.c_size_t)
Proc=bind('ProcessKey',c.c_int,c.c_size_t,c.c_int,c.c_int)
GS=bind('GetSchemaList',c.c_int,c.POINTER(c.c_void_p),c.POINTER(c.c_size_t))

with tempfile.TemporaryDirectory(prefix='probe-modekeys-', ignore_cleanup_errors=True) as tmp:
    user = Path(tmp)
    for p in src.glob('*.yaml'):
        if p.name not in ('user.yaml','installation.yaml'): shutil.copy2(p, user/p.name)
    for n in ('cn_dicts','en_dicts','opencc','lua'):
        if (src/n).is_dir(): shutil.copytree(src/n, user/n)
    t = Traits(c.sizeof(Traits)-c.sizeof(c.c_int), str(dll.parent/'data').encode(), str(user).encode(),
               b'p', b'p', b'1', b'rime.probe', None, 3, b'')
    Setup(c.byref(t)); Dep(c.byref(t))
    print('deploy_default', DC(b'default.yaml', b'config_version'))
    print('deploy_ice', DS(str(user/'rime_ice.schema.yaml').encode()))
    print('deploy_eng', DS(str(user/'melt_eng.schema.yaml').encode()))
    Init(c.byref(t))
    try:
        bd = user/'build'/'default.yaml'
        if bd.exists():
            txt = bd.read_text(encoding='utf-8', errors='replace')
            m = re.search(r'schema_list:(.*?)\n[a-z_]+:', txt, re.S)
            print('built_schema_list', (m.group(1).strip()[:200] if m else 'NONE'))
            kb = [l.strip() for l in txt.splitlines() if 'Control+Shift+1' in l or 'Control+Shift+exclam' in l]
            print('built_keybinder', kb)
        else:
            print('no build/default.yaml', sorted(p.name for p in (user/'build').glob('*'))[:20] if (user/'build').exists() else 'no build dir')
        s = Create(); print('session', s, 'select_ice', Sel(s, b'rime_ice'))
        buf = c.create_string_buffer(256)
        print('schema_now', Cur(s, buf, 256) and buf.value.decode())
        rel = 1<<30
        print('handled_1', Proc(s, ord('1'), 5)); Proc(s, ord('1'), 5|rel); time.sleep(0.2)
        print('schema_after_ctrl_shift_1', Cur(s, buf, 256) and buf.value.decode())
        print('direct_select_eng', Sel(s, b'melt_eng'), (Cur(s, buf, 256) and buf.value.decode()))
        print('handled_exclam', Proc(s, ord('!'), 5)); Proc(s, ord('!'), 5|rel); time.sleep(0.2)
        print('schema_after_exclam', Cur(s, buf, 256) and buf.value.decode())
        Destroy(s)
    finally:
        Fin()
