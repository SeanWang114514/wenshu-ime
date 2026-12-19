# -*- coding: utf-8 -*-
# 文枢输入法 图标方案 v2 生成器
import os, math, struct, hashlib
from PIL import Image, ImageDraw, ImageFont, ImageFilter

OUT = 'D:/VibeCoding/wenshu-ime/dev/icons/wenshu-v2'
SIZES = [16, 20, 24, 32, 48, 64]
SS = 6
WHITE = (255, 255, 255, 255)
GLYPH = {'zh': '中', 'en': 'A', 'brand': '文'}
FONT_CJK = ['C:/Windows/Fonts/msyhbd.ttc', 'C:/Windows/Fonts/simhei.ttf',
            'C:/Windows/Fonts/Dengb.ttf', 'C:/Windows/Fonts/msyh.ttc']
FONT_LABEL = ['C:/Windows/Fonts/msyh.ttc', 'C:/Windows/Fonts/simhei.ttf']

def load_font(candidates, size):
    for p in candidates:
        if os.path.isfile(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                continue
    return ImageFont.load_default()

def point_at(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)

def polyline_slice(segs, p, q):
    out = []
    for a, b, length, c in segs:
        s, e = c, c + length
        if e <= p or s >= q:
            continue
        if s < p:
            out.append(point_at(a, b, (p - s) / length))
        else:
            out.append(a)
        if e > q:
            out.append(point_at(a, b, (q - s) / length))
            break
        out.append(b)
    return out

def dashed_polyline(draw, points, fill, width, dash, gap, close=True):
    pts = list(points) + ([points[0]] if close else [])
    segs = []
    total = 0.0
    for a, b in zip(pts, pts[1:]):
        length = math.hypot(b[0]-a[0], b[1]-a[1])
        if length <= 0:
            continue
        segs.append((a, b, length, total))
        total += length
    pos, on = 0.0, True
    while pos < total - 0.01:
        end = min(pos + (dash if on else gap), total)
        if on:
            sub = polyline_slice(segs, pos, end)
            if len(sub) >= 2:
                draw.line(sub, fill=fill, width=width, joint='curve')
        pos, on = end, not on

def draw_centered_text(draw, text, font, W, y_offset=0.0):
    bbox = draw.textbbox((0, 0), text, font=font)
    tw, th = bbox[2]-bbox[0], bbox[3]-bbox[1]
    x = (W - tw) / 2.0 - bbox[0]
    y = (W - th) / 2.0 - bbox[1] + y_offset
    draw.text((x, y), text, font=font, fill=WHITE)

def make_icon(kind, size):
    W = size * SS
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    m = max(1, round(size * 0.09)) * SS
    box = (m, m, W-m, W-m)
    if kind == 'brand':
        lw = max(1, round(size * 0.075)) * SS
        radius = max(2, round(size * 0.22)) * SS
        d.rounded_rectangle(box, radius=radius, outline=WHITE, width=int(lw))
        fs = int(round(size * 0.60 * SS))
    else:
        lw = max(1, round(size * 0.055)) * SS
        dash = max(2, round(size * 0.20)) * SS
        gap = max(2, round(size * 0.16)) * SS
        pts = [(m, m), (W-m, m), (W-m, W-m), (m, W-m)]
        dashed_polyline(d, pts, WHITE, int(lw), dash, gap, close=True)
        fs = int(round(size * (0.64 if kind == 'en' else 0.60) * SS))
    font = load_font(FONT_CJK, fs)
    draw_centered_text(d, GLYPH[kind], font, W)
    return img.resize((size, size), Image.Resampling.LANCZOS)

def write_ico(path, images):
    n = len(images)
    entries, blobs = [], []
    offset = 6 + 16 * n
    for size, img in images:
        w, h = img.size
        px = list(img.convert('RGBA').get_flattened_data())
        color = bytearray()
        for y in range(h-1, -1, -1):
            for (r, g, b, a) in px[y*w:(y+1)*w]:
                color += bytes((b, g, r, a))
        color = bytes(color)
        mask = bytes(((w + 31)//32)*4 * h)
        dib = struct.pack('<IiiHHIIiiII', 40, w, h*2, 1, 32, 0,
                          len(color)+len(mask), 0, 0, 0, 0)
        data = dib + color + mask
        entries.append(struct.pack('<BBBBHHII', w if w < 256 else 0,
                                   h if h < 256 else 0, 0, 0, 1, 32, len(data), offset))
        blobs.append(data)
        offset += len(data)
    with open(path, 'wb') as f:
        f.write(struct.pack('<HHH', 0, 1, n))
        for e in entries:
            f.write(e)
        for b in blobs:
            f.write(b)

def verify_ico(path):
    with open(path, 'rb') as f:
        raw = f.read()
    res, typ, n = struct.unpack_from('<HHH', raw, 0)
    assert res == 0 and typ == 1, 'bad ICO header'
    sizes = []
    for i in range(n):
        w, h, _, _, planes, bpp, br, off = struct.unpack_from('<BBBBHHII', raw, 6+16*i)
        assert planes == 1 and bpp == 32, 'not 32bpp'
        sizes.append((w or 256, h or 256))
    im = Image.open(path)
    got = len(list(im.ico.sizes()))
    assert got == n, 'frame count mismatch: %d != %d' % (got, n)
    return sizes

def paste_shadowed(base, icon, xy):
    alpha = icon.getchannel('A')
    sh = Image.new('RGBA', icon.size, (15, 18, 22, 0))
    sh.putalpha(alpha.point(lambda a: int(a*0.40)).filter(ImageFilter.GaussianBlur(2.2)))
    base.alpha_composite(sh, (xy[0]+2, xy[1]+3))
    base.alpha_composite(icon, xy)

def make_preview(icons):
    PAD, COL_W, GAP = 36, 280, 24
    W, H = PAD*2 + COL_W*3 + GAP*2, 960
    canvas = Image.new('RGBA', (W, H), (247, 248, 250, 255))
    d = ImageDraw.Draw(canvas)
    f_title = load_font(FONT_LABEL, 30)
    f_sub = load_font(FONT_LABEL, 16)
    f_col = load_font(FONT_LABEL, 19)
    f_note = load_font(FONT_LABEL, 14)
    f_tiny = load_font(FONT_LABEL, 12)
    dark = (32, 36, 42, 255)
    d.text((PAD, 22), '文枢输入法 · 图标方案 v2', font=f_title, fill=dark)
    d.text((PAD, 62), '左：中英文状态（虚线框） | 右：文枢品牌（实线圆角框） | 全部透明底 · 纯白图形',
           font=f_sub, fill=(95, 102, 112, 255))
    cols = [('zh', '① 中文状态  zh.ico', '白色「中」+ 细虚线方框'),
            ('en', '② 英文状态  en.ico', '白色「A」+ 同款虚线方框'),
            ('brand', '③ 品牌标识  brand.ico', '白色「文」+ 实线圆角方框')]
    xs = [PAD + i*(COL_W+GAP) for i in range(3)]
    for x, (_, title, sub) in zip(xs, cols):
        d.text((x+10, 104), title, font=f_col, fill=dark)
        d.text((x+10, 132), sub, font=f_note, fill=(110, 118, 128, 255))
    y1, h1 = 166, 300
    d.rounded_rectangle((PAD, y1, W-PAD, y1+h1), radius=14, fill=(255,255,255,255),
                        outline=(220,224,230,255), width=2)
    d.text((PAD+12, y1+10), '浅色底（白底，附极淡投影以便辨识；实际图标为纯白透明）',
           font=f_note, fill=(120,126,136,255))
    for x, (kind, _, _) in zip(xs, cols):
        ic = icons[kind][64].resize((168,168), Image.Resampling.LANCZOS)
        paste_shadowed(canvas, ic, (x+(COL_W-168)//2, y1+60))
    y2, h2 = y1+h1+22, 220
    d.rounded_rectangle((PAD, y2, W-PAD, y2+h2), radius=14, fill=(32,36,42,255))
    d.text((PAD+12, y2+10), '深色底（任务栏常见深色场景 · 图标原样显示）',
           font=f_note, fill=(190,196,204,255))
    for x, (kind, _, _) in zip(xs, cols):
        ic = icons[kind][64].resize((140,140), Image.Resampling.LANCZOS)
        canvas.alpha_composite(ic, (x+(COL_W-140)//2, y2+44))
    y3, h3 = y2+h2+22, 176
    d.rounded_rectangle((PAD, y3, W-PAD, y3+h3), radius=14, fill=(32,36,42,255))
    d.text((PAD+12, y3+10), '原生尺寸实拍（16 / 20 / 24 / 32 / 48 / 64 px，深色底）',
           font=f_note, fill=(190,196,204,255))
    for x, (kind, _, _) in zip(xs, cols):
        cur, baseline = x+10, y3+110
        for s in SIZES:
            canvas.alpha_composite(icons[kind][s], (cur, baseline-s//2))
            d.text((cur+s/2-7, baseline+42), str(s), font=f_tiny, fill=(160,168,178,255))
            cur += s + 8
    d.text((PAD, H-24), '生成：Pillow 12.3.0 · 32bpp BGRA ICO（多尺寸，透明通道保留）',
           font=f_note, fill=(120,126,136,255))
    return canvas.convert('RGB')

def main():
    os.makedirs(OUT, exist_ok=True)
    icons = {}
    for kind in ('zh', 'en', 'brand'):
        icons[kind] = {s: make_icon(kind, s) for s in SIZES}
        p = os.path.join(OUT, kind + '.ico')
        write_ico(p, [(s, icons[kind][s]) for s in SIZES])
        print('ICO_SIZE', kind, verify_ico(p))
    p = os.path.join(OUT, 'preview.png')
    make_preview(icons).save(p)
    print('PREVIEW_SIZE', Image.open(p).size)
    for name in ['zh.ico', 'en.ico', 'brand.ico', 'preview.png']:
        fp = os.path.join(OUT, name)
        with open(fp, 'rb') as f:
            data = f.read()
        print('SHA256', name, hashlib.sha256(data).hexdigest(), len(data))

if __name__ == '__main__':
    main()
