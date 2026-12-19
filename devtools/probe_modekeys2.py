import ctypes as c, re, shutil, sys, tempfile, time
from pathlib import Path
class Traits(c.Structure):
    _fields_ = [('size', c.c_int), *[(n, c.c_char_p) for n in
                ('shared','user','name','code','version','app')],
                ('modules', c.c_void_p), ('level', c.c_int), ('log', c.c_char_p),
                ('prebuilt', c.c_char_p), ('staging', c.c_char_p)]
dll = Path(r'C:\Program Files\Wenshu\rime.dll')
src = Path(r'D:\VibeCoding\wenshu-ime\rime-sandbox')
lib = c.CDLL(str(dll))
def bind(n, r, *a):
    f = getattr(lib, 'Rime'+n); f.restype, f.argtypes = r, a; return f
Setup=bind('Setup',None,c.POINTER(Traits)); Dep=bind('DeployerInitialize',None,c.POINTER(Traits))
DC=bind('DeployConfigFile',c.c_int,c.c_char_p,c.c_char_p); DS=bind('DeploySchema',c.c_int,c.c_char_p)
Init=bind('Initialize',None,c.POINTER(Traits)); Fin=bind('Finalize',None)
Create=bind('CreateSession',c.c_size_t); Destroy=bind('DestroySession',c.c_int,c.c_size_t)
Sel=bind('SelectSchema',c.c_int,c.c_size_t,c.c_char_p); Cur=bind('GetCurrentSchema',c.c_int,c.c_size_t,c.c_char_p,c.c_size_t)
Proc=bind('ProcessKey',c.c_int,c.c_size_t,c.c_int,c.c_int)
getopt=bind('GetOption',c.c_int,c.c_size_t,c.c_char_p)

def run(extra_binding, label):
    with tempfile.TemporaryDirectory(prefix='probe2-', ignore_cleanup_errors=True) as tmp:
        user = Path(tmp)
        for p in src.glob('*.yaml'):
            if p.name not in ('user.yaml','installation.yaml'): shutil.copy2(p, user/p.name)
        for n in ('cn_dicts','en_dicts','opencc','lua'):
            if (src/n).is_dir(): shutil.copytree(src/n, user/n)
        cu = user/'default.custom.yaml'
        t0 = cu.read_text(encoding='utf-8-sig')
        t0 = t0.replace('    - { when: always, select: .next, accept: "Control+Shift+1" }',
                        '    - ' + extra_binding)
        cu.write_text(t0, encoding='utf-8')
        t = Traits(c.sizeof(Traits)-c.sizeof(c.c_int), str(dll.parent/'data').encode(), str(user).encode(),
                   b'p', b'p', b'1', b'rime.probe2', None, 3, b'')
        Setup(c.byref(t)); Dep(c.byref(t)); DC(b'default.yaml', b'config_version')
        DS(str(user/'rime_ice.schema.yaml').encode()); DS(str(user/'melt_eng.schema.yaml').encode())
        Init(c.byref(t))
        try:
            bd = (user/'build'/'default.yaml').read_text(encoding='utf-8', errors='replace')
            print(label, 'built:', [l.strip() for l in bd.splitlines() if 'Control+Shift+1' in l])
            s = Create(); Sel(s, b'rime_ice'); buf = c.create_string_buffer(256)
            rel = 1<<30
            print(label, 'handled', Proc(s, ord('1'), 5)); Proc(s, ord('1'), 5|rel); time.sleep(0.2)
            print(label, 'schema', Cur(s, buf, 256) and buf.value.decode())
            Destroy(s)
        finally:
            Fin()

run('{ when: always, select: melt_eng, accept: "Control+Shift+1" }', 'EXPLICIT')
run('{ when: always, select: .next, accept: "Control+Shift+1" }', 'NEXT')
