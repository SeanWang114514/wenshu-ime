p=r'C:\Users\SeanWang\AppData\Roaming\Wenshu\build\rime_ice.schema.yaml'
b=open(p,'rb').read()
lines=b.split(b'\n')
lone=[(i+1,repr(l[:60])) for i,l in enumerate(lines) if l.strip() and not l.endswith(b'\r')]
print('bytes',len(b),'lone',len(lone))
print(lone[:5])
import re
for i,l in enumerate(lines):
    s=l.decode('utf-8','replace')
    if '__build_info' in s or 'rime_ice.custom' in s or 'custom:' in s:
        print(i+1, repr(s[:120]))