import struct, sys
from pathlib import Path

def entries(path):
    raw = path.read_bytes()
    assert len(raw) >= 6 and raw[:4] == bytes((0,0,1,0)), path
    out = []
    for i in range(struct.unpack_from("<H", raw, 4)[0]):
        w,h,colors,res,planes,bpp,size,offset = struct.unpack_from("<BBBBHHII",raw,6+16*i)
        payload = raw[offset:offset+size]
        assert len(payload)==size and size>0, path
        out.append((256 if w==0 else w,256 if h==0 else h,bpp,payload))
    return out

def validate(blob,maxlen=1<<20):
    # Resource payload: one DIB or PNG, already extracted by the ICO reader.
    if len(blob)<6 or len(blob)>maxlen: return False
    count=struct.unpack_from("<H",blob,4)[0]
    if count==0: return False
    for i in range(count):
        p=6+i*16
        if p+16>len(blob): return False
        n,s=struct.unpack_from("<II",blob,p+8)
        # RT_ICON payloads are a single DIB/PNG; ICO directory offsets do not apply.
        if n==0 or s<n or s+n>len(blob): return False
    return True

if __name__ == "__main__":
    for loc in sys.argv[1:]:
        p=Path(loc)
        if p.is_file():
            print(p.name,[(w,h,b) for w,h,b,_ in entries(p)],bool(entries(p)))
        else:
            print(p,"absent")
