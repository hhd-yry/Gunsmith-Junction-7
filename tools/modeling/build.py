#!/usr/bin/env python3
"""生成手枪部件 .glb，自检并渲染预览图。

用法（任意目录）：
    python build.py barrel

输出：
    delivery/barrel.glb
    tools/modeling/preview/barrel_preview.png    三视图 + 尺寸标注
    tools/modeling/preview/barrel_context.png    装进 9 个槽位后的样子
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from gj7lib import glb, render
from gj7lib.mesh import MM, Mesh, add_lathe
from gj7lib.specs import SLOTS
from gj7lib.uv import pack_islands

ROOT = Path(__file__).resolve().parents[2]
DELIVERY = ROOT / "delivery"
PREVIEW = Path(__file__).resolve().parent / "preview"

BG = (0.94, 0.93, 0.91)
INK = (52, 50, 48)
RULE = (200, 196, 190)


def build_barrel() -> Mesh:
    """枪管：圆柱 + 膛口端加粗台阶 + 膛孔。包围盒 105 × 18 × 18 mm，原点在包围盒中心。"""
    m = Mesh()
    x0, x1 = -52.5, 52.5
    add_lathe(m, [
        (x0, 0.0),          # 后端面中心
        (x0, 7.2),          # 后端面
        (x0 + 0.8, 8.0),    # 后端倒角
        (-30.0, 8.0),       # 弹膛段
        (-29.0, 7.0),       # 过渡台阶
        (39.0, 7.0),        # 枪管主体
        (39.0, 8.6),        # 膛口台阶面
        (40.0, 9.0),        # 台阶倒角
        (x1 - 0.8, 9.0),    # 膛口加粗段
        (x1, 8.3),          # 膛口倒角
        (x1, 4.5),          # 膛口端面
        (x1 - 8.0, 4.5),    # 膛孔内壁
        (x1 - 8.0, 0.0),    # 膛孔底
    ], segments=20)
    return m


def _panel(P, N, T, color, cam: render.Camera, ss: int = 3) -> Image.Image:
    img, zbuf = render.render([{"P": P, "N": N, "T": T, "color": color}], cam, ss=ss, bg=BG)
    render.draw_segments(img, zbuf, cam, render.crease_segments(P, T), (0.10, 0.10, 0.12), ss=ss, alpha=0.55)
    return render.to_image(img, ss)


def preview(part: str, P, N, T, color, vlabel: str) -> Path:
    W, H = 1800, 920
    canvas = Image.new("RGB", (W, H), tuple(int(c * 255) for c in BG))
    draw = ImageDraw.Draw(canvas)
    f_title, f_dim = render.font(26), render.font(24)

    # A：3/4 视图
    cam = render.Camera(52, 22, W, 500).fit(P, pad=0.07)
    canvas.paste(_panel(P, N, T, color, cam), (0, 0))
    draw.text((24, 18), "3/4 视图", fill=INK, font=f_title)

    # B：侧视（从 +Z 看，枪口朝右）+ 尺寸标注
    pw, ph, oy = 1150, 420, 500
    cam = render.Camera(0, 0, pw, ph).fit(P, pad=0.2)
    canvas.paste(_panel(P, N, T, color, cam), (0, oy))
    draw.text((24, oy + 18), "侧视（从 +Z 看，枪口朝右）", fill=INK, font=f_title)
    mn, mx = P.min(axis=0), P.max(axis=0)
    a = cam.project([[mn[0], mn[1], 0.0]])[0]
    b = cam.project([[mx[0], mx[1], 0.0]])[0]
    y = oy + a[1] + 34
    draw.line([(a[0], y), (b[0], y)], fill=INK, width=2)
    for x in (a[0], b[0]):
        draw.line([(x, y - 9), (x, y + 9)], fill=INK, width=2)
        draw.line([(x, oy + a[1] + 8), (x, y - 9)], fill=RULE, width=1)
    label = f"{(mx[0] - mn[0]) / MM:.0f} mm"
    draw.text(((a[0] + b[0]) / 2 - draw.textlength(label, font=f_dim) / 2, y + 10), label, fill=INK, font=f_dim)
    x = b[0] + 34
    draw.line([(x, oy + a[1]), (x, oy + b[1])], fill=INK, width=2)
    for yy in (oy + a[1], oy + b[1]):
        draw.line([(x - 9, yy), (x + 9, yy)], fill=INK, width=2)
    draw.text((x + 14, oy + (a[1] + b[1]) / 2 - 17), vlabel, fill=INK, font=f_dim)

    # C：枪口端视
    cam = render.Camera(90, 0, W - pw, ph).fit(P, pad=0.14)
    canvas.paste(_panel(P, N, T, color, cam), (pw, oy))
    draw.text((pw + 24, oy + 18), "枪口端视（从 +X 看）", fill=INK, font=f_title)

    draw.line([(0, oy), (W, oy)], fill=RULE, width=1)
    draw.line([(pw, oy), (pw, H)], fill=RULE, width=1)
    out = PREVIEW / f"{part}_preview.png"
    canvas.save(out)
    return out


def context(part: str, P, N, T, color) -> Path:
    """把真实部件放进 9 个槽位，其余 8 件画成占位包围盒，看整体比例。"""
    W, H = 1600, 900
    Pw = P + np.array(next(s for s in SLOTS if s[0] == part)[3]) * MM
    boxes = [(sid, label, np.array(off) * MM, np.array(size) * MM / 2, col)
             for sid, label, size, off, col in SLOTS]
    corners = [c + h * np.array([sx, sy, sz]) for _, _, c, h, _ in boxes
               for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    cam = render.Camera(32, 20, W, H).fit(np.concatenate([Pw, np.array(corners)]), pad=0.08)
    img, zbuf = render.render([{"P": Pw, "N": N, "T": T, "color": color}], cam, ss=3, bg=BG)
    render.draw_segments(img, zbuf, cam, render.crease_segments(Pw, T), (0.10, 0.10, 0.12), ss=3, alpha=0.55)
    for sid, _label, c, h, col in boxes:
        if sid != part:
            render.draw_segments(img, zbuf, cam, render.box_edges(c, h), col, ss=3, alpha=0.9)
    im = render.to_image(img, 3)
    draw = ImageDraw.Draw(im, "RGBA")
    f = render.font(24)
    for sid, label, c, _h, col in boxes:
        x, y, _ = cam.project([c])[0]
        text = label + ("（实体）" if sid == part else "")
        tw = draw.textlength(text, font=f)
        box = [x - tw / 2 - 8, y - 18, x + tw / 2 + 8, y + 18]
        draw.rectangle(box, fill=(255, 255, 255, 215), outline=tuple(int(v * 255) for v in col) + (255,))
        draw.text((x - tw / 2, y - 17), text, fill=INK, font=f)
    draw.text((24, 18), "枪管装入 9 个槽位后的样子：其余 8 件为占位包围盒", fill=INK, font=render.font(26))
    out = PREVIEW / f"{part}_context.png"
    im.save(out)
    return out


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # Windows 控制台默认是 GBK
    part = sys.argv[1] if len(sys.argv) > 1 else "barrel"
    if part != "barrel":
        print("目前只实现了试样 barrel。需求书第 6 节：试样通过之前，不做后面的部件。")
        return 2
    _sid, _label, size, _off, color = next(s for s in SLOTS if s[0] == part)

    mesh = build_barrel()
    mesh.recenter()
    uv_info = pack_islands(mesh)
    P, N, T = mesh.arrays()
    out = DELIVERY / f"{part}.glb"
    glb.write_glb(out, part, P, N, np.array(mesh.uv), T, color)
    print(f"写出 {out.relative_to(ROOT)}（{out.stat().st_size} 字节，{len(P)} 顶点，{len(T)} 三角面）")
    print(f"UV：{uv_info['islands']} 个岛，打包填充率 {uv_info['fill'] * 100:.0f}%，"
          f"拉伸各向异性 {uv_info['stretch']:.2f}")

    rows = glb.check_glb(out, size)
    d = glb.read_glb(out)
    hit = glb.first_hit(d["P"], d["T"], (1.0, 0.0, 0.0), (-1.0, 0.0, 0.0))
    x_hit = (1.0 - hit[0]) / MM if hit else float("nan")
    rows.append((abs(x_hit - 44.5) < 0.01, "朝向：膛口在 +X",
                 f"沿轴线从 +X 射入，首个命中点 x = {x_hit:.2f} mm（膛孔底在 44.50 mm）"))

    print("\n自检（需求书第 8 节验收清单）")
    failed = 0
    for ok, name, detail in rows:
        print(f"  [{'通过' if ok else '失败'}] {name}：{detail}")
        failed += not ok

    PREVIEW.mkdir(parents=True, exist_ok=True)
    a = preview(part, P, N, T, color, f"直径 {size[1]:.0f} mm")
    b = context(part, P, N, T, color)
    print(f"\n预览图：{a.relative_to(ROOT)}、{b.relative_to(ROOT)}")
    print(f"自检结果：{'全部通过' if not failed else f'{failed} 项未通过'}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
