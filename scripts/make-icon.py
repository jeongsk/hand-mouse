#!/usr/bin/env python3
"""앱 아이콘을 만든다: Resources/icon/AppIcon.svg 와 Resources/AppIcon.icns.

빌드에는 필요 없다. 아이콘 모양을 바꿀 때만 실행한다.
  pip install cairosvg
  python3 scripts/make-icon.py
"""
import io
import os
import struct

import cairosvg

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SVG_PATH = os.path.join(ROOT, "Resources", "icon", "AppIcon.svg")
ICNS_PATH = os.path.join(ROOT, "Resources", "AppIcon.icns")
PREVIEW_PATH = os.path.join(ROOT, "Resources", "icon", "AppIcon-512.png")

# 손 뼈대: (점 목록, 색, 굵기)
PALM = [(470, 790), (392, 700), (404, 560), (486, 540), (566, 556), (630, 598), (600, 760), (470, 790)]
BONES = [
    # 접은 손가락 (중지, 약지, 새끼): 위로 올라갔다가 손바닥 쪽으로 굽는다
    ([(486, 540), (508, 470), (556, 462), (566, 520)], "#3A8FD6", 24),
    ([(566, 556), (600, 496), (644, 504), (642, 556)], "#3A8FD6", 22),
    ([(630, 598), (668, 556), (702, 574), (690, 620)], "#3A8FD6", 20),
    # 엄지
    ([(392, 700), (330, 640), (300, 578)], "#4FD1FF", 24),
    # 편 검지
    ([(404, 560), (398, 440), (394, 360), (390, 290)], "#7FE3FF", 28),
]
JOINT_R = {
    (470, 790): 17, (392, 700): 15, (404, 560): 15, (486, 540): 14,
    (566, 556): 14, (630, 598): 13,
}


def path_d(points):
    head, *rest = points
    return f"M{head[0]} {head[1]} " + " ".join(f"L{x} {y}" for x, y in rest)


def polyline(points, color, width, opacity=1.0, closed=False):
    d = path_d(points) + (" Z" if closed else "")
    return (f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" '
            f'stroke-opacity="{opacity}" stroke-linecap="round" stroke-linejoin="round"/>')


def build_svg():
    parts = []
    # 빛 번짐: 같은 선을 굵고 흐리게 두 번 깐다 (렌더러가 블러 필터를 못 써도 보이게)
    for extra, alpha in ((44, 0.10), (22, 0.20)):
        parts.append(polyline(PALM, "#4FD1FF", 26 + extra, alpha, closed=True))
        for pts, color, w in BONES:
            parts.append(polyline(pts, "#4FD1FF", w + extra, alpha))
    parts.append(polyline(PALM, "#4FD1FF", 26, closed=True))
    for pts, color, w in BONES:
        parts.append(polyline(pts, color, w))
    joints = {}
    for p in PALM:
        joints[p] = JOINT_R.get(p, 13)
    for pts, _, w in BONES:
        for p in pts[1:]:
            joints.setdefault(p, max(10, w // 2))
    del joints[(390, 290)]  # 검지 끝은 커서 기준점으로 따로 그린다
    del joints[(600, 760)]  # 손바닥 아래 모서리는 점 없이
    dots = "".join(f'<circle cx="{x}" cy="{y}" r="{r}"/>' for (x, y), r in joints.items())
    hand = "\n    ".join(parts)

    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#2B3A8F"/>
      <stop offset="1" stop-color="#0E1338"/>
    </linearGradient>
    <radialGradient id="halo" cx="0.42" cy="0.40" r="0.55">
      <stop offset="0" stop-color="#4FD1FF" stop-opacity="0.35"/>
      <stop offset="1" stop-color="#4FD1FF" stop-opacity="0"/>
    </radialGradient>
    <clipPath id="tile"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
  </defs>
  <!-- 바탕: macOS 아이콘 격자의 둥근 사각형 (1024 중 824) -->
  <rect x="100" y="112" width="824" height="824" rx="185" fill="#000000" fill-opacity="0.28"/>
  <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)"/>
  <g clip-path="url(#tile)">
    <rect x="100" y="100" width="824" height="824" fill="url(#halo)"/>
    <path d="M100 306 H924 M100 512 H924 M100 718 H924 M306 100 V924 M512 100 V924 M718 100 V924"
          stroke="#7FA8FF" stroke-opacity="0.10" stroke-width="3"/>
  </g>
  <rect x="102" y="102" width="820" height="820" rx="183" fill="none" stroke="#FFFFFF" stroke-opacity="0.12" stroke-width="4"/>
  <!-- 손 뼈대 (검지를 편 손) -->
  <g>
    {hand}
  </g>
  <g fill="#FFFFFF">{dots}</g>
  <!-- 커서 기준점: 검지 끝 -->
  <circle cx="390" cy="290" r="44" fill="#5CF2A0" fill-opacity="0.18"/>
  <circle cx="390" cy="290" r="30" fill="none" stroke="#5CF2A0" stroke-width="10"/>
  <circle cx="390" cy="290" r="13" fill="#5CF2A0"/>
  <!-- 마우스 커서 -->
  <g transform="translate(520 210) rotate(-8)">
    <path d="M6 14 L6 264 L68 206 L110 300 L154 280 L112 188 L196 182 Z" fill="#000000" fill-opacity="0.30"/>
    <path d="M0 0 L0 250 L62 192 L104 286 L148 266 L106 174 L190 168 Z"
          fill="#FFFFFF" stroke="#0E1338" stroke-width="16" stroke-linejoin="round"/>
  </g>
</svg>
"""


def png(svg, size):
    return cairosvg.svg2png(bytestring=svg.encode(), output_width=size, output_height=size)


def build_icns(svg):
    # PNG를 담는 항목들. (종류, 픽셀 크기)
    entries = [
        (b"icp4", 16), (b"icp5", 32), (b"ic11", 32), (b"ic12", 64),
        (b"ic07", 128), (b"ic13", 256), (b"ic08", 256), (b"ic14", 512),
        (b"ic09", 512), (b"ic10", 1024),
    ]
    cache = {}
    body = io.BytesIO()
    for kind, size in entries:
        data = cache.setdefault(size, png(svg, size))
        body.write(kind + struct.pack(">I", len(data) + 8) + data)
    blob = body.getvalue()
    return b"icns" + struct.pack(">I", len(blob) + 8) + blob


def main():
    svg = build_svg()
    os.makedirs(os.path.dirname(SVG_PATH), exist_ok=True)
    with open(SVG_PATH, "w", encoding="utf-8") as f:
        f.write(svg)
    with open(ICNS_PATH, "wb") as f:
        f.write(build_icns(svg))
    with open(PREVIEW_PATH, "wb") as f:
        f.write(png(svg, 512))
    print("만듦:", SVG_PATH, ICNS_PATH, PREVIEW_PATH)


if __name__ == "__main__":
    main()
