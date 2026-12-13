#!/usr/bin/env python3
"""README용 소개 영상(모션 그래픽)을 다시 만드는 스크립트.

실제 카메라 화면 없이 손 뼈대·커서·화면을 그려서 만듭니다.
필요한 것: python3, pycairo, cairosvg, ffmpeg, 나눔 글꼴(NanumSquareRound, NanumGothicCoding).

    HM_ICON=Resources/icon/AppIcon.svg python3 scripts/make-demo-video.py docs/media/handmouse-demo.mp4
    # 미리보기 PNG만: ... make-demo-video.py /tmp/f --preview=5,12.5
    # GIF: ffmpeg -i docs/media/handmouse-demo.mp4 -vf "fps=12,scale=720:-1:flags=lanczos,split[a][b];\
    #   [a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
    #   docs/media/handmouse-demo.gif
"""
import math
import subprocess
import sys

import cairo
import cairosvg

W, H, FPS = 1280, 720, 30
FONT = "NanumSquareRound"
MONO = "NanumGothicCoding"
import os
ICON_SVG = os.environ.get("HM_ICON", "Resources/icon/AppIcon.svg")


# ---------- 기본 도구 ----------
def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def smooth(x):
    x = clamp(x)
    return x * x * (3 - 2 * x)


def ease_out(x):
    x = clamp(x)
    return 1 - (1 - x) ** 3


def ease_in_out(x):
    x = clamp(x)
    return 4 * x ** 3 if x < 0.5 else 1 - (-2 * x + 2) ** 3 / 2


def seg(t, a, b):
    """t가 a~b 사이에서 0~1로."""
    return clamp((t - a) / (b - a)) if b > a else float(t >= a)


def lerp(a, b, t):
    return a + (b - a) * t


def hexrgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def mix(c1, c2, t):
    a, b = hexrgb(c1) if isinstance(c1, str) else c1, hexrgb(c2) if isinstance(c2, str) else c2
    return tuple(lerp(x, y, t) for x, y in zip(a, b))


def rgba(ctx, col, a=1.0):
    r, g, b = hexrgb(col) if isinstance(col, str) else col
    ctx.set_source_rgba(r, g, b, a)


def rrect(ctx, x, y, w, h, r):
    r = min(r, w / 2, h / 2)
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    ctx.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    ctx.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    ctx.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    ctx.close_path()


def text(ctx, s, x, y, size, col="#FFFFFF", a=1.0, bold=True, align="left", font=FONT):
    ctx.select_font_face(font, cairo.FONT_SLANT_NORMAL,
                         cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL)
    ctx.set_font_size(size)
    ext = ctx.text_extents(s)
    if align == "center":
        x -= ext.x_advance / 2
    elif align == "right":
        x -= ext.x_advance
    rgba(ctx, col, a)
    ctx.move_to(x, y)
    ctx.show_text(s)
    ctx.new_path()
    return ext.x_advance


def text_w(ctx, s, size, bold=True, font=FONT):
    ctx.select_font_face(font, cairo.FONT_SLANT_NORMAL,
                         cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL)
    ctx.set_font_size(size)
    return ctx.text_extents(s).x_advance


def pill(ctx, s, x, y, size=20, fg="#FFFFFF", bg="#2B3A8F", a=1.0, align="left", border=None, pad=14):
    w = text_w(ctx, s, size) + pad * 2
    h = size + 16
    if align == "center":
        x -= w / 2
    elif align == "right":
        x -= w
    rrect(ctx, x, y, w, h, h / 2)
    rgba(ctx, bg, a)
    ctx.fill_preserve()
    if border:
        rgba(ctx, border, a)
        ctx.set_line_width(2)
        ctx.stroke()
    else:
        ctx.new_path()
    text(ctx, s, x + pad, y + h / 2 + size * 0.36, size, fg, a)
    return w


def keycap(ctx, label, x, y, w, h, pressed, a=1.0):
    """키보드 키. pressed는 0~1."""
    dy = 4 * pressed
    rrect(ctx, x, y + 6, w, h, 12)
    rgba(ctx, "#05081C", 0.6 * a)
    ctx.fill()
    rrect(ctx, x, y + dy, w, h, 12)
    rgba(ctx, mix("#232C66", "#1E8FC0", pressed), a)
    ctx.fill_preserve()
    rgba(ctx, mix("#4A5AA8", "#7FE3FF", pressed), a)
    ctx.set_line_width(2)
    ctx.stroke()
    if pressed > 0.05:
        rrect(ctx, x - 6, y + dy - 6, w + 12, h + 12, 16)
        rgba(ctx, "#4FD1FF", 0.25 * pressed * a)
        ctx.set_line_width(6)
        ctx.stroke()
    text(ctx, label, x + w / 2, y + dy + h / 2 + 8, 22, "#FFFFFF", a, align="center")


CURSOR = [(0, 0), (0, 250), (62, 192), (104, 286), (148, 266), (106, 174), (190, 168)]


def draw_cursor(ctx, x, y, s=0.12, a=1.0):
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(s, s)
    ctx.move_to(*CURSOR[0])
    for p in CURSOR[1:]:
        ctx.line_to(*p)
    ctx.close_path()
    rgba(ctx, "#FFFFFF", a)
    ctx.fill_preserve()
    rgba(ctx, "#0E1338", a)
    ctx.set_line_width(16)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    ctx.stroke()
    ctx.restore()


def background(ctx):
    g = cairo.LinearGradient(0, 0, 0, H)
    g.add_color_stop_rgb(0, *hexrgb("#1A2466"))
    g.add_color_stop_rgb(1, *hexrgb("#0A0E2C"))
    ctx.set_source(g)
    ctx.paint()
    halo = cairo.RadialGradient(W * 0.3, H * 0.35, 0, W * 0.3, H * 0.35, W * 0.7)
    halo.add_color_stop_rgba(0, *hexrgb("#4FD1FF"), 0.12)
    halo.add_color_stop_rgba(1, *hexrgb("#4FD1FF"), 0)
    ctx.set_source(halo)
    ctx.paint()
    rgba(ctx, "#7FA8FF", 0.05)
    ctx.set_line_width(1.5)
    for x in range(0, W + 1, 80):
        ctx.move_to(x, 0)
        ctx.line_to(x, H)
    for y in range(0, H + 1, 80):
        ctx.move_to(0, y)
        ctx.line_to(W, y)
    ctx.stroke()


# ---------- 손 뼈대 ----------
FINGERS = {
    "index": dict(mcp=(-0.30, -1.15), ang=-7, L=(0.50, 0.31, 0.25)),
    "middle": dict(mcp=(-0.06, -1.22), ang=-1, L=(0.54, 0.35, 0.26)),
    "ring": dict(mcp=(0.18, -1.16), ang=5, L=(0.49, 0.32, 0.24)),
    "pinky": dict(mcp=(0.38, -1.03), ang=12, L=(0.39, 0.25, 0.21)),
}
THUMB_CMC = (-0.26, -0.30)
THUMB_L = (0.36, 0.30, 0.25)

POSES = {
    "point": dict(index=0, middle=1, ring=1, pinky=1, thumb=0.25),
    "precision": dict(index=0, middle=1, ring=1, pinky=1, thumb=1.0),
    "palm": dict(index=0, middle=0, ring=0, pinky=0, thumb=0.0),
    "two": dict(index=0, middle=0, ring=1, pinky=1, thumb=0.45),
    "fist": dict(index=1, middle=1, ring=1, pinky=1, thumb=0.75),
    "relaxed": dict(index=0.35, middle=0.45, ring=0.55, pinky=0.6, thumb=0.3),
}


def pose_mix(a, b, t):
    pa, pb = POSES[a] if isinstance(a, str) else a, POSES[b] if isinstance(b, str) else b
    return {k: lerp(pa[k], pb[k], smooth(t)) for k in pa}


def finger_points(f, curl):
    mx, my = f["mcp"]
    a = math.radians(f["ang"])
    ux, uy = math.sin(a), -math.cos(a)
    bends = (curl * 80, curl * 100, curl * 70)
    pts = [(mx, my)]
    s, cum = 0.0, 0.0
    for L, b in zip(f["L"], bends):
        cum += b
        s += L * math.cos(math.radians(cum))
        lat = 0.05 * math.sin(math.radians(cum)) * curl
        pts.append((mx + ux * s - lat, my + uy * s))
    return pts


def thumb_points(fold):
    angs = (lerp(-58, -15, fold), lerp(-50, 22, fold), lerp(-44, 62, fold))
    x, y = THUMB_CMC
    pts = [(x, y)]
    for L, a in zip(THUMB_L, angs):
        r = math.radians(a)
        x += L * math.sin(r)
        y -= L * math.cos(r)
        pts.append((x, y))
    return pts


EXT = "#4FD1FF"
EXT_HI = "#7FE3FF"
FOLD = "#2F64A8"


def draw_hand(ctx, cx, cy, sc, pose, a=1.0, ref=True, glow=1.0):
    def P(p):
        return cx + p[0] * sc, cy + p[1] * sc

    wrist = (0.0, 0.0)
    chains = []  # (points, color, width)
    for name in ("pinky", "ring", "middle", "index"):
        c = pose[name]
        pts = [wrist] + finger_points(FINGERS[name], c)
        col = mix(EXT_HI if name == "index" else EXT, FOLD, smooth(c))
        chains.append((pts, col, 0.085))
    tp = [wrist] + thumb_points(pose["thumb"])
    chains.append((tp, mix(EXT, FOLD, smooth((pose["thumb"] - 0.4) / 0.6)), 0.08))
    row = [FINGERS[n]["mcp"] for n in ("index", "middle", "ring", "pinky")]
    palm = [wrist, THUMB_CMC] + row + [(0.36, -0.30), wrist]

    # 손바닥 면
    ctx.move_to(*P(palm[0]))
    for p in palm[1:]:
        ctx.line_to(*P(p))
    ctx.close_path()
    rgba(ctx, "#4FD1FF", 0.06 * a)
    ctx.fill()

    ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    passes = [(2.8, 0.08 * glow), (1.8, 0.18 * glow), (1.0, 1.0)]
    for mult, al in passes:
        # 손바닥 윤곽
        ctx.move_to(*P(palm[0]))
        for p in palm[1:]:
            ctx.line_to(*P(p))
        rgba(ctx, EXT, al * a)
        ctx.set_line_width(0.075 * sc * mult)
        ctx.stroke()
        for pts, col, w in chains:
            ctx.move_to(*P(pts[1]))
            for p in pts[2:]:
                ctx.line_to(*P(p))
            rgba(ctx, col, al * a)
            ctx.set_line_width(w * sc * mult)
            ctx.stroke()
    # 관절
    for pts, col, w in chains:
        for i, p in enumerate(pts[1:]):
            x, y = P(p)
            ctx.arc(x, y, 0.035 * sc * (1.0 if i < 3 else 0.9), 0, 2 * math.pi)
            rgba(ctx, "#FFFFFF", 0.95 * a)
            ctx.fill()
    x, y = P(wrist)
    ctx.arc(x, y, 0.045 * sc, 0, 2 * math.pi)
    ctx.fill()
    if ref:
        tip = P(finger_points(FINGERS["index"], pose["index"])[-1])
        ra = a * ref if isinstance(ref, float) else a
        ctx.arc(tip[0], tip[1], 0.10 * sc, 0, 2 * math.pi)
        rgba(ctx, "#5CF2A0", 0.18 * ra)
        ctx.fill()
        ctx.arc(tip[0], tip[1], 0.068 * sc, 0, 2 * math.pi)
        rgba(ctx, "#5CF2A0", ra)
        ctx.set_line_width(0.022 * sc)
        ctx.stroke()
        ctx.arc(tip[0], tip[1], 0.03 * sc, 0, 2 * math.pi)
        ctx.fill()


# ---------- 공통 화면 요소 ----------
PANEL = (60, 168, 440, 446)
SCREEN = (560, 168, 660, 446)
HAND_C = (280, 565)
HAND_S = 105


def guide_panel(ctx, state, shape, state_col="#FFFFFF", a=1.0):
    x, y, w, h = PANEL
    rrect(ctx, x, y, w, h, 26)
    rgba(ctx, "#070B26", 0.72 * a)
    ctx.fill_preserve()
    rgba(ctx, "#4FD1FF", 0.25 * a)
    ctx.set_line_width(2)
    ctx.stroke()
    text(ctx, "손모양 가이드", x + 24, y + 36, 16, "#8FA2E0", a, bold=False)
    text(ctx, state, x + 24, y + 74, 30, state_col, a)
    text(ctx, "손 모양: " + shape, x + 24, y + 104, 18, "#B9C6F2", a, bold=False)


def finger_row(ctx, pose, x, y, a=1.0, size=17):
    names = [("thumb", "엄지"), ("index", "검지"), ("middle", "중지"), ("ring", "약지"), ("pinky", "새끼")]
    for i, (k, n) in enumerate(names):
        c = pose[k] if k != "thumb" else clamp((pose[k] - 0.4) / 0.6)
        col = mix(EXT, FOLD, smooth(c))
        text(ctx, n, x + i * 52, y, size, col, a)


def screen_frame(ctx, a=1.0):
    x, y, w, h = SCREEN
    rrect(ctx, x - 10, y - 10, w + 20, h + 20, 30)
    rgba(ctx, "#05081C", 0.85 * a)
    ctx.fill()
    rrect(ctx, x - 10, y - 10, w + 20, h + 20, 30)
    rgba(ctx, "#5A6BC0", 0.5 * a)
    ctx.set_line_width(2)
    ctx.stroke()


def screen_clip(ctx):
    x, y, w, h = SCREEN
    rrect(ctx, x, y, w, h, 20)
    ctx.clip()


def wallpaper(ctx, ox=0.0, c1="#3B4FB8", c2="#7A3FA0", label=None, dock=True):
    x, y, w, h = SCREEN
    g = cairo.LinearGradient(x + ox, y, x + ox + w, y + h)
    g.add_color_stop_rgb(0, *hexrgb(c1))
    g.add_color_stop_rgb(1, *hexrgb(c2))
    ctx.rectangle(x + ox, y, w, h)
    ctx.set_source(g)
    ctx.fill()
    # 메뉴 막대
    ctx.rectangle(x + ox, y, w, 26)
    rgba(ctx, "#0A0E2C", 0.45)
    ctx.fill()
    text(ctx, "Finder   파일   편집   보기", x + ox + 40, y + 18, 13, "#FFFFFF", 0.9, bold=False)
    # 메뉴 막대의 HandMouse 손 아이콘
    hx, hy = x + ox + w - 70, y + 13
    ctx.arc(hx, hy, 8, 0, 2 * math.pi)
    rgba(ctx, "#7FE3FF", 0.95)
    ctx.set_line_width(2)
    ctx.stroke()
    # 독
    if not dock:
        cols = []
    else:
        rrect(ctx, x + ox + w / 2 - 150, y + h - 54, 300, 44, 14)
        rgba(ctx, "#FFFFFF", 0.18)
        ctx.fill()
        cols = ["#4FD1FF", "#FF8A65", "#5CF2A0", "#FFD54F", "#B39DFF", "#FF6FB5"]
    for i, c in enumerate(cols):
        rrect(ctx, x + ox + w / 2 - 136 + i * 46, y + h - 48, 32, 32, 8)
        rgba(ctx, c, 0.9)
        ctx.fill()
    if label:
        text(ctx, label, x + ox + w / 2, y + h / 2 + 20, 64, "#FFFFFF", 0.22, align="center")


def window(ctx, x, y, w, h, title="", a=1.0, body=None):
    rrect(ctx, x + 4, y + 8, w, h, 12)
    rgba(ctx, "#000000", 0.25 * a)
    ctx.fill()
    rrect(ctx, x, y, w, h, 12)
    rgba(ctx, "#F4F6FC", a)
    ctx.fill()
    ctx.save()
    rrect(ctx, x, y, w, h, 12)
    ctx.clip()
    ctx.rectangle(x, y, w, 30)
    rgba(ctx, "#DDE2F2", a)
    ctx.fill()
    for i, c in enumerate(["#FF5F57", "#FEBC2E", "#28C840"]):
        ctx.arc(x + 18 + i * 18, y + 15, 5.5, 0, 2 * math.pi)
        rgba(ctx, c, a)
        ctx.fill()
    if title:
        text(ctx, title, x + w / 2, y + 20, 13, "#3A4270", a, align="center")
    if body:
        ctx.rectangle(x, y + 30, w, h - 30)
        ctx.clip()
        body(x, y + 30, w, h - 30)
    ctx.restore()


def lines_block(ctx, x, y, w, n, a=1.0, seed=0, gap=22):
    for i in range(n):
        frac = 0.55 + 0.4 * ((math.sin((i + seed) * 12.9898) * 43758.5453) % 1)
        rrect(ctx, x, y + i * gap, w * frac, 9, 4.5)
        rgba(ctx, "#B4BCD8", a)
        ctx.fill()


def scene_header(ctx, title, sub, a=1.0, idx=None, total=None):
    text(ctx, title, 60, 92, 42, "#FFFFFF", a)
    text(ctx, sub, 62, 132, 21, "#A9B8E8", a, bold=False)
    if idx is not None:
        for i in range(total):
            x = W - 60 - (total - 1 - i) * 22
            ctx.arc(x, 82, 6 if i == idx else 4, 0, 2 * math.pi)
            rgba(ctx, "#7FE3FF" if i == idx else "#4A5AA8", a)
            ctx.fill()


def keys_row(ctx, keys, x, y, a=1.0):
    """keys: [(label, pressed)]"""
    cx = x
    for i, (lab, pr) in enumerate(keys):
        w = text_w(ctx, lab, 22) + 40
        if i:
            text(ctx, "+", cx + 6, y + 34, 26, "#8FA2E0", a)
            cx += 30
        keycap(ctx, lab, cx, y, w, 48, pr, a)
        cx += w + 8
    return cx


def badge(ctx, s, t, a=1.0, y=None):
    """화면 가운데 위 큰 제스처 표시."""
    if t <= 0:
        return
    al = smooth(t / 0.15) * (1 - smooth((t - 1.1) / 0.35)) * a
    if al <= 0:
        return
    sc = 0.9 + 0.1 * ease_out(t / 0.2)
    x, yy, w, h = SCREEN
    cy = y if y is not None else yy + h / 2
    ctx.save()
    ctx.translate(x + w / 2, cy)
    ctx.scale(sc, sc)
    bw = text_w(ctx, s, 28) + 60
    rrect(ctx, -bw / 2, -34, bw, 68, 34)
    rgba(ctx, "#0A0E2C", 0.82 * al)
    ctx.fill_preserve()
    rgba(ctx, "#7FE3FF", 0.8 * al)
    ctx.set_line_width(2.5)
    ctx.stroke()
    text(ctx, s, 0, 10, 28, "#FFFFFF", al, align="center")
    ctx.restore()


def info(ctx, lines, a=1.0):
    for j, s in enumerate(lines):
        text(ctx, s, PANEL[0] + PANEL[2] - 24, PANEL[1] + 140 + j * 24, 16, "#8FA2E0", a, bold=False,
             align="right")


def option_chip(ctx, a=1.0, label="Option 누른 채"):
    x, y, w, h = PANEL
    pill(ctx, label, x + w - 20, y + 20, 15, "#0A0E2C", "#7FE3FF", a, align="right", pad=12)


# ---------- 장면 ----------
ICON = None


def load_icon(path, size=320):
    png = cairosvg.svg2png(url=path, output_width=size, output_height=size)
    import io
    return cairo.ImageSurface.create_from_png(io.BytesIO(png))


def sc_intro(ctx, t, d):
    k = ease_out(t / 0.9)
    s = 0.55 + 0.45 * k
    ctx.save()
    ctx.translate(W / 2, 290)
    halo = cairo.RadialGradient(0, 0, 0, 0, 0, 260)
    halo.add_color_stop_rgba(0, *hexrgb("#4FD1FF"), 0.35 * k)
    halo.add_color_stop_rgba(1, *hexrgb("#4FD1FF"), 0)
    ctx.set_source(halo)
    ctx.paint()
    ctx.rotate((1 - k) * -0.25)
    ctx.scale(s * 0.75, s * 0.75)
    ctx.set_source_surface(ICON, -160, -160)
    ctx.paint_with_alpha(k)
    ctx.restore()
    a2 = smooth((t - 0.6) / 0.5)
    text(ctx, "HandMouse", W / 2, 520 + 12 * (1 - a2), 64, "#FFFFFF", a2, align="center")
    a3 = smooth((t - 1.0) / 0.5)
    text(ctx, "맥북 카메라로 손을 읽어 커서를 움직이는 메뉴 막대 앱", W / 2, 572, 26, "#A9B8E8", a3,
         bold=False, align="center")
    a4 = smooth((t - 1.5) / 0.5)
    text(ctx, "macOS 13 이상  ·  내장 카메라  ·  개인용", W / 2, 622, 18, "#6F80C4", a4, bold=False,
         align="center")


def sc_concept(ctx, t, d):
    scene_header(ctx, "Option을 누르는 동안만 손을 따라가요",
                 "책상 위 낮은 손으로. 키를 떼면 손은 그냥 쉬어요.")
    press = smooth((t - 0.5) / 0.2) * (1 - smooth((t - 2.6) / 0.2))
    keycap(ctx, "Option", 150, 420, 200, 70, press)
    text(ctx, "왼쪽 Option", 250, 540, 18, "#8FA2E0", bold=False, align="center")
    # 메뉴 막대 상태
    mx, my = 150, 250
    rrect(ctx, mx, my, 220, 44, 12)
    rgba(ctx, "#070B26", 0.8)
    ctx.fill()
    ctx.arc(mx + 30, my + 22, 11, 0, 2 * math.pi)
    rgba(ctx, "#7FE3FF")
    if press > 0.5:
        ctx.fill()
    else:
        ctx.set_line_width(2.5)
        ctx.stroke()
    text(ctx, "조작 중" if press > 0.5 else "대기", mx + 56, my + 29, 19, "#FFFFFF")
    text(ctx, "메뉴 막대 아이콘", mx + 110, my + 70, 15, "#8FA2E0", bold=False, align="center")
    # 손
    pose = pose_mix("relaxed", "point", press)
    a = 0.25 + 0.75 * press
    wob = math.sin(t * 2.2) * 0.12 * press
    draw_hand(ctx, 780 + wob * 150, 610, 165, pose, a=a, ref=press > 0.3, glow=press)
    # 커서
    draw_cursor(ctx, 1010 + wob * 300, 260 + math.cos(t * 2.2) * 30 * press, 0.16, 0.3 + 0.7 * press)
    if press < 0.5:
        text(ctx, "키를 떼면 커서는 그대로", 1000, 640, 18, "#6F80C4", 1 - press, bold=False, align="center")


def make_gesture(title, sub, body):
    def fn(ctx, t, d, idx=None, total=None):
        scene_header(ctx, title, sub, idx=idx, total=total)
        body(ctx, t, d)
    return fn


def g_pointer(ctx, t, d):
    p = t / d
    dx = 0.42 * math.sin(2 * math.pi * p * 0.9)
    dy = 0.20 * math.sin(2 * math.pi * p * 1.8)
    guide_panel(ctx, "포인터", "검지")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0] + dx * 90, HAND_C[1] + dy * 90, HAND_S, POSES["point"])
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx)
    x, y, w, h = SCREEN
    for i, n in enumerate(["문서", "사진", "메모"]):
        rrect(ctx, x + w - 90, y + 50 + i * 84, 52, 52, 10)
        rgba(ctx, "#FFFFFF", 0.85)
        ctx.fill()
        text(ctx, n, x + w - 64, y + 122 + i * 84, 13, "#FFFFFF", align="center")
    # 궤적
    for k in range(14, 0, -1):
        q = max(0.0, p - k * 0.012)
        tx = x + w * 0.42 + 600 * 0.42 * math.sin(2 * math.pi * q * 0.9) * 0.62
        ty = y + h * 0.48 + 420 * 0.20 * math.sin(2 * math.pi * q * 1.8) * 0.9
        ctx.arc(tx, ty, 3.5, 0, 2 * math.pi)
        rgba(ctx, "#7FE3FF", 0.5 * (1 - k / 14))
        ctx.fill()
    cx = x + w * 0.42 + 600 * dx * 0.62
    cy = y + h * 0.48 + 420 * dy * 0.9
    draw_cursor(ctx, cx, cy, 0.14)
    ctx.restore()
    finger_row(ctx, POSES["point"], PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)


def g_precision(ctx, t, d):
    p = t / d
    fold = smooth((p - 0.38) / 0.08)
    pose = pose_mix("point", "precision", fold)
    # 커서: 손 이동을 적분, 정밀 모드에서는 30%
    x, y, w, h = SCREEN
    steps = int(p * 120)
    cx = 0.0
    prev = 0.0
    for i in range(1, steps + 1):
        q = i / 120
        hx = 0.35 * math.sin(2 * math.pi * q * 1.25)
        f = lerp(1.0, 0.3, smooth((q - 0.38) / 0.08))
        cx += (hx - prev) * f
        prev = hx
    hx = 0.35 * math.sin(2 * math.pi * p * 1.25)
    state = "정밀 포인터" if fold > 0.5 else "포인터"
    guide_panel(ctx, state, "검지" + (" · 정밀 (느리게)" if fold > 0.5 else ""),
                "#FF7EC8" if fold > 0.5 else "#FFFFFF")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0] + hx * 90, HAND_C[1], HAND_S, pose)
    finger_row(ctx, pose, PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#2E3F9E", c2="#2B6A8F")

    def body(bx, by, bw, bh):
        # 작은 버튼 줄
        for i in range(9):
            rrect(ctx, bx + 24 + i * 34, by + 16, 26, 22, 5)
            rgba(ctx, "#C9D0EA" if i != 6 else "#FF7EC8", 1)
            ctx.fill()
        lines_block(ctx, bx + 24, by + 64, bw - 48, 6, seed=3)
    window(ctx, x + 70, y + 70, 520, 300, "편집기", body=body)
    ccx = x + 330 + cx * 560
    ccy = y + 70 + 30 + 27
    draw_cursor(ctx, ccx, ccy, 0.12)
    ctx.restore()
    # 속도 막대 (화면 위)
    sp = lerp(1.0, 0.3, fold)
    bx, by = SCREEN[0] + SCREEN[2] - 400, SCREEN[1] + SCREEN[3] - 118
    rrect(ctx, bx - 16, by - 12, 380, 40, 20)
    rgba(ctx, "#0A0E2C", 0.8)
    ctx.fill()
    text(ctx, "커서 속도", bx, by + 14, 15, "#8FA2E0", bold=False)
    rrect(ctx, bx + 80, by + 2, 200, 14, 7)
    rgba(ctx, "#1C2560")
    ctx.fill()
    rrect(ctx, bx + 80, by + 2, 200 * sp, 14, 7)
    rgba(ctx, mix("#7FE3FF", "#FF7EC8", fold))
    ctx.fill()
    text(ctx, f"{int(round(sp * 100))}%", bx + 292, by + 15, 16, "#FFFFFF")


def g_click(ctx, t, d):
    p = t / d
    l_press = smooth((p - 0.15) / 0.05) * (1 - smooth((p - 0.3) / 0.05))
    r_press = smooth((p - 0.55) / 0.05) * (1 - smooth((p - 0.7) / 0.05))
    guide_panel(ctx, "포인터", "검지")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0], HAND_C[1] - 30 + math.sin(t * 3) * 4, HAND_S * 0.86, POSES["point"])
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#30409C", c2="#5B3A9A", dock=False)
    # 파일 아이콘
    fx, fy = x + 250, y + 60
    sel = smooth((p - 0.17) / 0.05)
    rrect(ctx, fx - 14, fy - 14, 108, 120, 12)
    rgba(ctx, "#7FE3FF", 0.25 * sel)
    ctx.fill()
    rrect(ctx, fx + 10, fy, 60, 72, 8)
    rgba(ctx, "#FFFFFF", 0.95)
    ctx.fill()
    text(ctx, "기획안.pdf", fx + 40, fy + 96, 14, "#FFFFFF", align="center")
    cx, cy = fx + 52, fy + 44
    # 왼쪽 클릭 물결
    lt = (p - 0.17) * d
    if 0 < lt < 0.6:
        ctx.arc(cx, cy, 8 + 60 * ease_out(lt / 0.6), 0, 2 * math.pi)
        rgba(ctx, "#FFFFFF", 0.7 * (1 - lt / 0.6))
        ctx.set_line_width(3)
        ctx.stroke()
    rt = (p - 0.57) * d
    if 0 < rt < 0.6:
        ctx.arc(cx, cy, 8 + 60 * ease_out(rt / 0.6), 0, 2 * math.pi)
        rgba(ctx, "#FFD54F", 0.8 * (1 - rt / 0.6))
        ctx.set_line_width(3)
        ctx.stroke()
    menu = smooth((p - 0.58) / 0.06)
    if menu > 0:
        mx, my = cx + 12, cy + 8
        rrect(ctx, mx, my, 190, 132, 10)
        rgba(ctx, "#F4F6FC", 0.97 * menu)
        ctx.fill()
        for i, s in enumerate(["열기", "이름 변경", "복사", "휴지통으로 이동"]):
            if i == 0:
                rrect(ctx, mx + 6, my + 8, 178, 26, 6)
                rgba(ctx, "#3A7BFF", menu)
                ctx.fill()
            text(ctx, s, mx + 18, my + 27 + i * 30, 15, "#FFFFFF" if i == 0 else "#2A3160", menu, bold=False)
    draw_cursor(ctx, cx, cy, 0.14)
    ctx.restore()
    # 키 (화면 아래)
    kx, ky = x + 40, y + h - 168
    rrect(ctx, kx - 18, ky - 16, 470, 150, 20)
    rgba(ctx, "#0A0E2C", 0.8)
    ctx.fill()
    keys_row(ctx, [("Option", 1.0), ("Command", l_press)], kx, ky)
    text(ctx, "왼쪽 클릭", kx + 330, ky + 32, 17, "#7FE3FF", 0.4 + 0.6 * smooth((p - 0.15) / 0.05), bold=False)
    keys_row(ctx, [("Option", 1.0), ("Control", r_press)], kx, ky + 64)
    text(ctx, "오른쪽 클릭", kx + 330, ky + 96, 17, "#FFD54F", 0.4 + 0.6 * smooth((p - 0.55) / 0.05), bold=False)


def g_scroll(ctx, t, d):
    p = t / d
    hy = 0.22 * math.sin(2 * math.pi * p * 1.1 - 0.4)
    guide_panel(ctx, "스크롤", "두 손가락")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0], HAND_C[1] + 20 + hy * 110, HAND_S, POSES["two"], ref=False)
    finger_row(ctx, POSES["two"], PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    # 위아래 화살표
    ax = PANEL[0] + PANEL[2] - 60
    for sgn in (-1, 1):
        ctx.move_to(ax, PANEL[1] + 300 + sgn * 70)
        ctx.line_to(ax - 12, PANEL[1] + 300 + sgn * 52)
        ctx.line_to(ax + 12, PANEL[1] + 300 + sgn * 52)
        ctx.close_path()
        rgba(ctx, "#7FE3FF", 0.6)
        ctx.fill()
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#25358A", c2="#3A2F7A")
    off = (0.22 - hy) * 900  # 손을 올리면 내용도 올라감

    def body(bx, by, bw, bh):
        for blk in range(8):
            yy = by + 20 + blk * 140 - off
            rrect(ctx, bx + 26, yy, 220, 16, 8)
            rgba(ctx, "#3A4270")
            ctx.fill()
            lines_block(ctx, bx + 26, yy + 34, bw - 52, 4, seed=blk)
    window(ctx, x + 80, y + 50, 500, 360, "읽을거리", body=body)
    # 스크롤 막대
    sb = clamp(off / 700)
    rrect(ctx, x + 566, y + 92 + sb * 220, 6, 80, 3)
    rgba(ctx, "#8A93B8", 0.8)
    ctx.fill()
    draw_cursor(ctx, x + 330, y + 230, 0.14)
    ctx.restore()


def g_backfwd(ctx, t, d):
    p = t / d
    sw = ease_in_out(seg(t, 1.0, 1.22))
    back = smooth(seg(t, 1.25, 1.7))
    hx = -0.2 + 0.55 * sw - 0.35 * smooth(seg(t, 2.0, 2.8))
    guide_panel(ctx, "두 손가락 넘기는 중" if 0.9 < t < 1.6 else "스크롤", "두 손가락")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0] + hx * 120, HAND_C[1] + 10, HAND_S, POSES["two"], ref=False)
    finger_row(ctx, POSES["two"], PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    if 0.95 < t < 1.5:
        a = 1 - seg(t, 1.2, 1.5)
        for k in range(3):
            ctx.move_to(PANEL[0] + 150 + k * 30, PANEL[1] + 250)
            ctx.line_to(PANEL[0] + 168 + k * 30, PANEL[1] + 268)
            ctx.line_to(PANEL[0] + 150 + k * 30, PANEL[1] + 286)
            rgba(ctx, "#7FE3FF", a * 0.8)
            ctx.set_line_width(5)
            ctx.stroke()
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#2E3A90", c2="#2A5D86")

    def body(bx, by, bw, bh):
        rrect(ctx, bx + 80, by + 8, bw - 100, 24, 12)
        rgba(ctx, "#DDE2F2")
        ctx.fill()
        for i, sg in enumerate((1, -1)):
            ccx = bx + 30 + i * 26
            ctx.move_to(ccx + 4 * sg, by + 13)
            ctx.line_to(ccx - 4 * sg, by + 20)
            ctx.line_to(ccx + 4 * sg, by + 27)
            rgba(ctx, "#3A4270")
            ctx.set_line_width(2.5)
            ctx.stroke()
        text(ctx, "news.example / 2페이지" if back < 0.5 else "news.example / 1페이지", bx + 96, by + 25, 13,
             "#3A4270", bold=False)
        ctx.save()
        ctx.rectangle(bx, by + 40, bw, bh - 40)
        ctx.clip()
        for page, ox, col in ((2, back * bw, "#FF8A65"), (1, (back - 1) * bw, "#5CF2A0")):
            ctx.rectangle(bx + ox, by + 40, bw, bh - 40)
            rgba(ctx, "#F4F6FC")
            ctx.fill()
            rrect(ctx, bx + ox + 26, by + 60, 180, 110, 10)
            rgba(ctx, col, 0.8)
            ctx.fill()
            text(ctx, f"{page}페이지", bx + ox + 116, by + 124, 24, "#FFFFFF", align="center")
            lines_block(ctx, bx + ox + 226, by + 64, bw - 260, 4, seed=page * 5)
            lines_block(ctx, bx + ox + 26, by + 190, bw - 52, 4, seed=page * 7)
        ctx.restore()
    window(ctx, x + 60, y + 50, 540, 360, "브라우저", body=body)
    draw_cursor(ctx, x + 420, y + 300, 0.14)
    badge(ctx, "Command + [   뒤로", t - 1.22)
    ctx.restore()


def g_desktop(ctx, t, d):
    sw = ease_in_out(seg(t, 1.0, 1.2))
    slide = ease_in_out(seg(t, 1.2, 1.75))
    hx = 0.25 - 0.6 * sw + 0.35 * smooth(seg(t, 2.0, 2.8))
    guide_panel(ctx, "손바닥 넘기는 중" if 0.9 < t < 1.6 else "커서 멈춤", "손바닥")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0] + hx * 120, HAND_C[1] - 5, HAND_S * 0.95, POSES["palm"], ref=False)
    finger_row(ctx, POSES["palm"], PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, ox=-slide * w, label="데스크탑 1")
    wallpaper(ctx, ox=(1 - slide) * w, c1="#1F7A8C", c2="#2B3A8F", label="데스크탑 2")
    window(ctx, x + 100 - slide * w, y + 80, 300, 200, "메일",
           body=lambda bx, by, bw, bh: lines_block(ctx, bx + 20, by + 20, bw - 40, 6))
    window(ctx, x + 260 + (1 - slide) * w, y + 100, 320, 220, "터미널",
           body=lambda bx, by, bw, bh: lines_block(ctx, bx + 20, by + 20, bw - 40, 6, seed=9))
    for i in range(2):
        ctx.arc(x + w / 2 - 10 + i * 20, y + 44, 5, 0, 2 * math.pi)
        rgba(ctx, "#FFFFFF", 0.95 if (i == 1) == (slide > 0.5) else 0.35)
        ctx.fill()
    badge(ctx, "Control + →   다음 데스크탑", t - 1.2, y=y + 110)
    ctx.restore()
    info(ctx, ["트랙패드와 같은 방향"])


def g_mission(ctx, t, d):
    sw = ease_in_out(seg(t, 1.0, 1.2))
    open_ = ease_in_out(seg(t, 1.2, 1.8))
    hy = 0.15 - 0.5 * sw + 0.35 * smooth(seg(t, 2.1, 2.9))
    guide_panel(ctx, "손바닥 넘기는 중" if 0.9 < t < 1.6 else "커서 멈춤", "손바닥")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0], HAND_C[1] - 15 + hy * 110, HAND_S * 0.9, POSES["palm"], ref=False)
    finger_row(ctx, POSES["palm"], PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    info(ctx, ["위로: Mission Control", "아래로: 앱 창 모아 보기"])
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#33449E", c2="#6A3C96")
    ctx.rectangle(x, y, w, h)
    rgba(ctx, "#05081C", 0.35 * open_)
    ctx.fill()
    wins = [
        ((90, 70, 360, 240), (50, 150, 170, 120), "메일", 1),
        ((200, 120, 380, 250), (245, 150, 170, 120), "브라우저", 2),
        ((140, 170, 330, 210), (440, 150, 170, 120), "메모", 3),
    ]
    for (a0, a1, nm, sd) in wins:
        rx, ry, rw, rh = (lerp(a0[i], a1[i], open_) for i in range(4))
        window(ctx, x + rx, y + ry, rw, rh, nm,
               body=lambda bx, by, bw, bh, sd=sd: lines_block(ctx, bx + 14, by + 14, bw - 28,
                                                            max(2, int(bh / 26)), seed=sd, gap=max(12, bh / 9)))
        if open_ > 0.6:
            text(ctx, nm, x + rx + rw / 2, y + ry + rh + 26, 15, "#FFFFFF", smooth((open_ - 0.6) / 0.4),
                 align="center")
    badge(ctx, "Control + ↑   Mission Control", t - 1.2, y=y + 70)
    ctx.restore()


def g_freeze(ctx, t, d):
    p = t / d
    k1 = seg(p, 0.22, 0.3)
    k2 = seg(p, 0.68, 0.76)
    pose = pose_mix(pose_mix("point", "fist", k1), "point", k2)
    # 손: 오른쪽으로 → (주먹) 왼쪽으로 되돌림 → 다시 오른쪽
    hx = lerp(-0.35, 0.2, smooth(seg(p, 0.0, 0.22))) - 0.55 * smooth(seg(p, 0.32, 0.64)) \
        + 0.55 * smooth(seg(p, 0.78, 1.0))
    moving = (1 - k1) + k2 > 0.5
    guide_panel(ctx, "포인터" if moving else "커서 멈춤", "검지" if moving else "주먹",
                "#FFFFFF" if moving else "#FFD54F")
    option_chip(ctx)
    draw_hand(ctx, HAND_C[0] + hx * 150, HAND_C[1] - 10, HAND_S, pose, ref=moving)
    finger_row(ctx, pose, PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    info(ctx, ["트랙패드에서 손을 떼고", "옮기는 것처럼"])
    x, y, w, h = SCREEN
    screen_frame(ctx)
    ctx.save()
    screen_clip(ctx)
    wallpaper(ctx, c1="#2B3A8F", c2="#1F7A8C")
    # 커서는 검지일 때만 이동
    c = lerp(0, 0.55, smooth(seg(p, 0.0, 0.22))) + 0.55 * smooth(seg(p, 0.78, 1.0))
    cx = x + 80 + c * 480
    cy = y + h / 2
    ctx.move_to(x + 80, cy + 40)
    ctx.line_to(cx, cy + 40)
    rgba(ctx, "#7FE3FF", 0.5)
    ctx.set_line_width(3)
    ctx.set_dash([6, 8])
    ctx.stroke()
    ctx.set_dash([])
    if not moving:
        ctx.arc(cx + 8, cy + 14, 34, 0, 2 * math.pi)
        rgba(ctx, "#FFD54F", 0.25 + 0.15 * math.sin(t * 10))
        ctx.fill()
        pill(ctx, "커서 멈춤", cx + 8, cy - 70, 17, "#0A0E2C", "#FFD54F", align="center")
    draw_cursor(ctx, cx, cy, 0.15)
    ctx.restore()


def sc_guide(ctx, t, d):
    scene_header(ctx, "손모양 가이드와 손 보정 마법사",
                 "앱이 손을 어떻게 읽는지 보고, 여섯 동작으로 내 손에 맞춰요")
    # 가이드 패널 (손 모양 순환)
    cyc = ["point", "palm", "two", "fist"]
    names = {"point": "검지", "palm": "손바닥", "two": "두 손가락", "fist": "주먹"}
    states = {"point": "포인터", "palm": "커서 멈춤", "two": "스크롤", "fist": "커서 멈춤"}
    ph = t / d * 4
    i = int(ph) % 4
    f = smooth((ph - int(ph) - 0.75) / 0.25)
    a_, b_ = cyc[i], cyc[(i + 1) % 4]
    pose = pose_mix(a_, b_, f)
    cur = a_ if f < 0.5 else b_
    guide_panel(ctx, states[cur], names[cur])
    draw_hand(ctx, HAND_C[0], HAND_C[1] + 10, HAND_S, pose, ref=cur == "point")
    finger_row(ctx, pose, PANEL[0] + 24, PANEL[1] + PANEL[3] - 22)
    # 색 설명
    lx, ly = PANEL[0] + PANEL[2] - 130, PANEL[1] + 140
    for j, (col, s) in enumerate([(EXT, "편 손가락"), (FOLD, "접은 손가락"), ("#5CF2A0", "커서 기준점")]):
        ctx.arc(lx + 7, ly + j * 24 - 5, 6, 0, 2 * math.pi)
        rgba(ctx, col)
        ctx.fill()
        text(ctx, s, lx + 20, ly + j * 24, 15, "#B9C6F2", bold=False)
    # 보정 단계
    x, y, w, h = SCREEN
    rrect(ctx, x, y, w, h, 26)
    rgba(ctx, "#070B26", 0.72)
    ctx.fill_preserve()
    rgba(ctx, "#4FD1FF", 0.25)
    ctx.set_line_width(2)
    ctx.stroke()
    text(ctx, "손 보정…", x + 30, y + 48, 26, "#FFFFFF")
    text(ctx, "메뉴 막대에서 열어요. 끝나면 바뀐 값을 보고 적용해요.", x + 30, y + 78, 16, "#8FA2E0",
         bold=False)
    steps = ["검지로 가리키기", "편한 범위 훑기", "엄지 접기", "손바닥 펴기", "두 손가락", "주먹"]
    for j, s in enumerate(steps):
        done = smooth((t - 0.3 - j * 0.42) / 0.2)
        yy = y + 128 + j * 44
        ctx.arc(x + 46, yy - 6, 13, 0, 2 * math.pi)
        rgba(ctx, mix("#1C2560", "#5CF2A0", done))
        ctx.fill()
        if done > 0.5:
            ctx.move_to(x + 39, yy - 6)
            ctx.line_to(x + 45, yy)
            ctx.line_to(x + 54, yy - 13)
            rgba(ctx, "#0A0E2C")
            ctx.set_line_width(3)
            ctx.stroke()
        else:
            text(ctx, str(j + 1), x + 46, yy, 14, "#8FA2E0", align="center")
        text(ctx, s, x + 74, yy, 20, mix("#8FA2E0", "#FFFFFF", done))
    res = smooth((t - 3.0) / 0.3)
    text(ctx, "커서 감도 · 손 모양 기준 · 정밀 모드 기준", x + 30, y + h - 30, 17, "#5CF2A0", res)


def sc_outro(ctx, t, d):
    k = ease_out(t / 0.7)
    ctx.save()
    ctx.translate(W / 2, 250)
    ctx.scale(0.5 * (0.8 + 0.2 * k), 0.5 * (0.8 + 0.2 * k))
    ctx.set_source_surface(ICON, -160, -160)
    ctx.paint_with_alpha(k)
    ctx.restore()
    text(ctx, "HandMouse", W / 2, 400, 52, "#FFFFFF", k, align="center")
    items = [("카메라 영상은 저장하거나 밖으로 보내지 않아요", 0.4),
             ("업데이트는 ./scripts/update.sh 한 줄로", 0.7),
             ("github.com/jeongsk/hand-mouse", 1.0)]
    for j, (s, d0) in enumerate(items):
        a = smooth((t - d0) / 0.4)
        text(ctx, s, W / 2, 470 + j * 44, 22 if j < 2 else 20, "#A9B8E8" if j < 2 else "#7FE3FF", a,
             bold=j == 2, align="center")


GESTURES = [
    ("커서 움직이기", "Option을 누른 채 검지만 펴고 손을 움직여요", g_pointer, 3.4),
    ("정밀 모드", "검지로 가리키다 엄지를 접으면 30% 속도로 느려져요", g_precision, 3.6),
    ("클릭과 오른쪽 클릭", "Option을 누른 채 Command는 왼쪽, Control은 오른쪽 클릭", g_click, 3.4),
    ("두 손가락 스크롤", "검지·중지만 펴고 위아래로 움직이면 스크롤돼요", g_scroll, 3.2),
    ("뒤로 / 앞으로", "두 손가락을 옆으로 휙 넘기면 Command+[ / Command+]", g_backfwd, 3.2),
    ("데스크탑 넘기기", "다섯 손가락 편 손바닥을 옆으로 휙 넘겨요", g_desktop, 3.2),
    ("Mission Control", "편 손바닥을 위로 휙 올리면 모든 창이 펼쳐져요", g_mission, 3.2),
    ("커서 멈춤", "주먹·손바닥·두 손가락일 때는 커서가 그 자리에 멈춰요", g_freeze, 3.4),
]

SCENES = [("intro", sc_intro, 3.4), ("concept", sc_concept, 3.4)]
for i, (ti, su, fn, du) in enumerate(GESTURES):
    def mk(ti=ti, su=su, fn=fn, i=i):
        def f(ctx, t, d):
            scene_header(ctx, ti, su, idx=i, total=len(GESTURES))
            fn(ctx, t, d)
        return f
    SCENES.append((ti, mk(), du))
SCENES += [("guide", sc_guide, 3.8), ("outro", sc_outro, 3.4)]
TOTAL = sum(s[2] for s in SCENES)
FADE = 0.25


def render_frame(ctx, T):
    background(ctx)
    acc = 0.0
    for name, fn, d in SCENES:
        if T < acc + d or name == SCENES[-1][0]:
            t = min(T - acc, d)
            a = smooth(t / FADE) * (1 - smooth((t - (d - FADE)) / FADE))
            if name == "intro":
                a = 1 - smooth((t - (d - FADE)) / FADE)
            if name == "outro":
                a = smooth(t / FADE)
            ctx.push_group()
            fn(ctx, t, d)
            ctx.pop_group_to_source()
            ctx.paint_with_alpha(a)
            return
        acc += d


def main():
    global ICON
    out = sys.argv[1]
    ICON = load_icon(ICON_SVG)
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    ctx = cairo.Context(surf)
    if len(sys.argv) > 2 and sys.argv[2].startswith("--preview="):
        for ts in sys.argv[2].split("=", 1)[1].split(","):
            render_frame(ctx, float(ts))
            surf.write_to_png(f"{out}_{ts}.png")
        return
    n = int(TOTAL * FPS)
    proc = subprocess.Popen([
        "ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra",
        "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
        "-c:v", "libx264", "-preset", "slow", "-crf", "24", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", out], stdin=subprocess.PIPE)
    for i in range(n):
        render_frame(ctx, i / FPS)
        surf.flush()
        proc.stdin.write(surf.get_data())
    proc.stdin.close()
    proc.wait()
    print(f"frames={n} seconds={TOTAL:.1f}")


if __name__ == "__main__":
    main()
