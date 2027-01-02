from PIL import Image
im = Image.open(r"C:\Users\SeanWang\.dsh\attachments\v1\objects\98\9846dccfbffcb6af32115d4b1175bc253c72d85f0bfaed3b320bc28b3030c30a").convert("L")
w,h = im.size
print("size", w, h)
crop = im.crop((165, 158, 1160, 205))
px = crop.load()
cw,ch = crop.size
cols = []
for x in range(cw):
    dark = sum(1 for y in range(ch) if px[x,y] < 110)
    cols.append(dark)
runs = 0
prev = False
for d in cols:
    cur = d >= 2
    if cur and not prev: runs += 1
    prev = cur
print("blob runs:", runs)
