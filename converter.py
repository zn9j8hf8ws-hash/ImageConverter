#!/usr/bin/env python3
"""Batch image converter / resizer / logo stamper - called by macOS native app.

Usage: converter.py <format|keep> <size|-> <quality> <logo|-> <mode> <file1> [file2 ...]

  format   目标格式扩展名，keep 表示保持原格式
  size     目标边长（正方形，例如 800），- 表示不改尺寸
  quality  JPG / WebP 质量 50-100（PNG 等无损格式忽略此参数）
  logo     PNG 图片路径，- 表示不加 logo；贴图位置固定距左 20px、距顶 20px
  mode     非正方形图处理方式：crop 裁剪 / blur 模糊背景 / stretch 边缘拉伸 / white 白边

处理顺序：按 EXIF 摆正 -> 缩放到目标尺寸 -> 叠加 logo -> 一次编码
stdout 协议（每行一条）:
  PROGRESS:<已处理>:<总数>
  OK:<源文件名>:<输出文件名>
  NONE:<源文件名>:<原因>      未发生任何改动
  SKIP:<源文件名>:<原因>      处理失败或被跳过
  DONE:<成功>:<跳过>
"""

import sys
from pathlib import Path
from PIL import Image, ImageOps, features

# Pillow 11.3+ 自带 AVIF 读写，不再需要 pillow-avif-plugin
AVIF_OK = features.check('avif')

SUPPORTED = {'.jpg', '.jpeg', '.png', '.webp', '.avif',
             '.bmp', '.tiff', '.tif', '.gif'}

# 这些格式的保存没有 quality 概念，界面上的滑块对它们不生效
LOSSLESS = {'.png', '.bmp', '.tiff', '.tif', '.gif'}

LOGO_LEFT = 20
LOGO_TOP = 20


def strip_all_suffixes(path: Path) -> str:
    """去掉全部扩展名。'photo.jpg.avif' -> 'photo'"""
    name = path.name
    while True:
        stem = Path(name).stem
        if stem == name:
            break
        name = stem
    return name


def unique_path(path: Path) -> Path:
    """若文件已存在，追加 _1、_2…"""
    if not path.exists():
        return path
    stem = strip_all_suffixes(path)
    parent = path.parent
    ext = path.suffix
    n = 1
    while True:
        new = parent / f"{stem}_{n}{ext}"
        if not new.exists():
            return new
        n += 1


def parse_size(raw: str):
    """'800' / '800x800' / '-' -> 边长元组或 None"""
    s = (raw or '').strip().lower().replace('×', 'x').replace('*', 'x')
    if s in ('', '-', 'orig', 'none'):
        return None
    if 'x' in s:
        a, b = s.split('x')[:2]
        w, h = int(a), int(b)
    else:
        w = h = int(s)
    if w <= 0 or h <= 0:
        raise ValueError('尺寸必须大于 0')
    return (w, h)


def has_alpha(img) -> bool:
    return img.mode in ('RGBA', 'LA', 'PA') or 'transparency' in img.info


def stamp_logo(img: Image.Image, logo: Image.Image) -> Image.Image:
    """把 logo 原样贴到左上角，距左 20px、距顶 20px，不缩放 logo。"""
    canvas = img.convert('RGBA')
    layer = Image.new('RGBA', canvas.size, (0, 0, 0, 0))
    layer.paste(logo, (LOGO_LEFT, LOGO_TOP), logo)
    return Image.alpha_composite(canvas, layer)


def pad_edge(img: Image.Image, size) -> Image.Image:
    """把缩到不超标的非正方形图补成正方形：
    每行取左右最外 2-3 个像素的平均色，水平拉满两侧；横图则按列取上下边缘色。"""
    W, H = size
    w, h = img.size
    if (w, h) == (W, H):
        return img
    canvas = img.resize((1, 1), Image.BOX).resize((W, H), Image.NEAREST)
    left, top = (W - w) // 2, (H - h) // 2
    if w < W:
        k = min(3, w)
        lw, rw = left, W - w - left
        if lw > 0:
            strip = img.crop((0, 0, k, h)).resize((1, h), Image.BOX)
            canvas.paste(strip.resize((lw, h), Image.NEAREST), (0, top))
        if rw > 0:
            strip = img.crop((w - k, 0, w, h)).resize((1, h), Image.BOX)
            canvas.paste(strip.resize((rw, h), Image.NEAREST), (left + w, top))
    if h < H:
        k = min(3, h)
        th, bh = top, H - h - top
        if th > 0:
            strip = img.crop((0, 0, w, k)).resize((w, 1), Image.BOX)
            canvas.paste(strip.resize((w, th), Image.NEAREST), (left, 0))
        if bh > 0:
            strip = img.crop((0, h - k, w, h)).resize((w, 1), Image.BOX)
            canvas.paste(strip.resize((w, bh), Image.NEAREST), (left, top + h))
    canvas.paste(img, (left, top))
    return canvas


def pad_white(img: Image.Image, size) -> Image.Image:
    W, H = size
    w, h = img.size
    if (w, h) == (W, H):
        return img
    canvas = Image.new('RGB', size, (255, 255, 255))
    left, top = (W - w) // 2, (H - h) // 2
    if has_alpha(img):
        rgba = img.convert('RGBA')
        canvas.paste(rgba, (left, top), rgba.split()[-1])
    else:
        canvas.paste(img.convert('RGB'), (left, top))
    return canvas


def pad_blur(img: Image.Image, src: Image.Image, size) -> Image.Image:
    """背景用整张图居中铺满后重度模糊，再把等比缩小后的原图贴中央。"""
    from PIL import ImageFilter
    W, H = size
    if img.size == (W, H):
        return img
    w0, h0 = src.size
    cover = src.convert('RGB')
    s = max(W / w0, H / h0)
    cw, ch = max(W, int(round(w0 * s))), max(H, int(round(h0 * s)))
    cover = cover.resize((cw, ch), Image.LANCZOS)
    cx, cy = (cw - W) // 2, (ch - H) // 2
    cover = cover.crop((cx, cy, cx + W, cy + H)).filter(ImageFilter.GaussianBlur(max(8, W // 25)))
    w, h = img.size
    left, top = (W - w) // 2, (H - h) // 2
    if has_alpha(img):
        rgba = img.convert('RGBA')
        cover.paste(rgba, (left, top), rgba.split()[-1])
    else:
        cover.paste(img.convert('RGB'), (left, top))
    return cover


def fit_square(img: Image.Image, src: Image.Image, size, mode: str) -> Image.Image:
    """把非正方形图处理成 size×size。mode: crop/blur/stretch/white"""
    W, H = size
    w0, h0 = src.size
    if mode == 'crop':
        s = min(w0, h0)
        left, top = (w0 - s) // 2, (h0 - s) // 2
        return img.crop((left, top, left + s, top + s)).resize((W, H), Image.LANCZOS)
    scale = min(W / w0, H / h0)
    nw = max(1, int(round(w0 * scale)))
    nh = max(1, int(round(h0 * scale)))
    small = img.resize((nw, nh), Image.LANCZOS)
    if mode == 'white':
        return pad_white(small, size)
    if mode == 'blur':
        return pad_blur(small, src, size)
    return pad_edge(small, size)


def save_image(img: Image.Image, dst: Path, ext: str, quality: int) -> None:
    kw = {}
    if ext in ('.jpg', '.jpeg'):
        if has_alpha(img):
            # 透明区域铺白底，而不是变黑
            rgba = img if img.mode == 'RGBA' else img.convert('RGBA')
            bg = Image.new('RGB', rgba.size, (255, 255, 255))
            bg.paste(rgba, mask=rgba.split()[-1])
            img = bg
        elif img.mode not in ('RGB', 'L'):
            img = img.convert('RGB')
        kw = dict(quality=quality, optimize=True, progressive=True)
    elif ext == '.webp':
        if img.mode not in ('RGB', 'RGBA'):
            img = img.convert('RGBA' if has_alpha(img) else 'RGB')
        kw = dict(quality=quality, method=4)
    elif ext == '.png':
        if img.mode == 'P':
            img = img.convert('RGBA' if has_alpha(img) else 'RGB')
        kw = dict(optimize=True)
    elif ext == '.gif':
        if img.mode not in ('P', 'L'):
            img = img.convert('P', palette=Image.ADAPTIVE)
    elif ext in ('.bmp', '.tiff', '.tif'):
        if img.mode == 'P':
            img = img.convert('RGBA' if has_alpha(img) else 'RGB')
    img.save(dst, **kw)


def main() -> None:
    if len(sys.argv) < 7:
        print('Usage: converter.py <format|keep> <size|-> <quality> <logo|-> <mode> <file1> [file2 ...]',
              file=sys.stderr)
        sys.exit(2)

    fmt_arg = sys.argv[1].lower()

    try:
        size = parse_size(sys.argv[2])
    except ValueError as e:
        print(f'ERROR:尺寸参数无效:{e}', file=sys.stderr)
        sys.exit(2)

    try:
        quality = max(50, min(100, int(float(sys.argv[3]))))
    except ValueError:
        quality = 90

    logo = None
    logo_arg = sys.argv[4]
    if logo_arg not in ('-', ''):
        try:
            logo = Image.open(logo_arg)
            logo = ImageOps.exif_transpose(logo)
            logo.load()
            logo = logo.convert('RGBA')
        except Exception as e:
            print(f'ERROR:无法读取 logo:{e}', file=sys.stderr)
            sys.exit(2)

    mode = sys.argv[5].lower()
    if mode not in ('crop', 'blur', 'stretch', 'white'):
        mode = 'blur'

    files = [Path(a) for a in sys.argv[6:]]
    total = len(files)
    ok = skipped = 0

    for idx, src in enumerate(files, 1):
        print(f'PROGRESS:{idx}:{total}', flush=True)

        if not src.is_file() or src.suffix.lower() not in SUPPORTED:
            print(f'SKIP:{src.name}:不支持的格式', flush=True)
            skipped += 1
            continue

        if src.suffix.lower() == '.avif' and not AVIF_OK:
            print(f'SKIP:{src.name}:当前 Pillow 不支持 AVIF（需 11.3 及以上）', flush=True)
            skipped += 1
            continue

        fmt_ext = src.suffix.lower() if fmt_arg == 'keep' else '.' + fmt_arg
        if fmt_ext == '.jpeg':
            fmt_ext = '.jpg'

        try:
            img = Image.open(src)
            img = ImageOps.exif_transpose(img)   # 按 EXIF 方向摆正，避免旋转错
            img.load()
            w0, h0 = img.size
        except Exception as e:
            print(f'SKIP:{src.name}:{e}', flush=True)
            skipped += 1
            continue

        same_fmt = fmt_ext == src.suffix.lower()
        same_size = size is None or (w0, h0) == size

        if same_fmt and same_size and logo is None:
            print(f'NONE:{src.name}:格式与尺寸均未变化', flush=True)
            continue

        base = strip_all_suffixes(src)
        tag = '' if same_size else f'_{size[0]}x{size[1]}'
        if logo is not None:
            tag += '_logo'
        dst = unique_path(src.parent / f'{base}{tag}{fmt_ext}')

        try:
            if img.mode == 'P' and not same_size:
                img = img.convert('RGBA' if has_alpha(img) else 'RGB')
            if not same_size:
                if w0 == h0:
                    img = img.resize(size, Image.LANCZOS)
                else:
                    img = fit_square(img, img, size, mode)
            if logo is not None:
                img = stamp_logo(img, logo)
            save_image(img, dst, fmt_ext, quality)
            print(f'OK:{src.name}:{dst.name}', flush=True)
            ok += 1
        except Exception as e:
            print(f'SKIP:{src.name}:{e}', flush=True)
            skipped += 1

    print(f'DONE:{ok}:{skipped}', flush=True)


if __name__ == '__main__':
    main()
