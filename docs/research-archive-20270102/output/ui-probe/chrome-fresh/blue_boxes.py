from pathlib import Path
from PIL import Image
import json
root=Path(r'D:\VibeCoding\微信输入法逆向\output\ui-probe\chrome2')
print([p.name for p in root.iterdir() if p.is_file()])
for name in ['crop-after-280ms.png','crop-after-630ms.png','crop-after-1130ms.png','crop-restored.png']:
    p=root/name
    if not p.exists(): continue
    im=Image.open(p).convert('RGB'); pix=im.load(); xs=[]; ys=[]
    for y in range(im.height):
        for x in range(im.width):
            r,g,b=pix[x,y]
            if b>200 and r<110 and g<160 and b-r>100:
                xs.append(x); ys.append(y)
    if xs:
        # connected rows
        rows=sorted(set(ys)); groups=[]; start=prev=rows[0]
        for y in rows[1:]:
            if y>prev+1: groups.append((start,prev)); start=y
            prev=y
        groups.append((start,prev))
        print(name,im.size,[(a,b,min(x for x,yy in zip(xs,ys) if a<=yy<=b),max(x for x,yy in zip(xs,ys) if a<=yy<=b)) for a,b in groups])
    else: print(name,'no blue')
