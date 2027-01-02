import os,datetime
def t(x): return datetime.datetime.fromtimestamp(x).strftime('%Y-%m-%d %H:%M:%S')
for v in (1796467308,1796538899):
    print(v, t(v))
base=os.path.expandvars(r'%APPDATA%\Wenshu')
for f in ('default.custom.yaml','rime_ice.custom.yaml','symbols_v.custom.yaml','rime_ice.schema.yaml','build/rime_ice.schema.yaml'):
    p=os.path.join(base,f.replace('/',os.sep))
    if os.path.exists(p):
        m=os.path.getmtime(p); print(f, int(m), t(m))
    else: print(f,'MISSING')