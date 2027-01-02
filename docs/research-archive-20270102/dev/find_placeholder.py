import pathlib, sys
needles = {"utf8": "原始输入".encode("utf-8"), "utf16": "原始输入".encode("utf-16-le")}
roots = [pathlib.Path(r"C:\Program Files\Wenshu"), pathlib.Path(r"C:\Users\SeanWang\AppData\Roaming\Wenshu")]
for root in roots:
    for p in root.rglob("*"):
        if not p.is_file(): continue
        if p.suffix.lower() in (".png",".ico",".gguf",".db",".bin",".log",".txt",".yaml",".lua",".dict"): continue
        try: data = p.read_bytes()
        except Exception: continue
        for name, n in needles.items():
            i = data.find(n)
            if i >= 0: print(f"{p} :: {name} @ {i}")
