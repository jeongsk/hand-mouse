/* HandMouse 홍보 페이지 동작 (외부 라이브러리 없음) */
(() => {
  "use strict";

  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const $ = (s, el = document) => el.querySelector(s);
  const $$ = (s, el = document) => Array.from(el.querySelectorAll(s));
  const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
  const lerp = (a, b, t) => a + (b - a) * t;
  const ease = (t) => 1 - Math.pow(1 - clamp(t), 3);
  const easeInOut = (t) => { t = clamp(t); return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; };
  const SVGNS = "http://www.w3.org/2000/svg";

  /* ================= 손 뼈대 모델 =================
     앱의 손모양 가이드처럼 손목, 엄지, 네 손가락의 관절을 그린다.
     좌표계는 200 × 240. 손가락마다 편 자세와 접은 자세를 두고 사이를 섞는다. */
  const WRIST = [100, 222];
  const FINGERS = {
    thumb: { base: [66, 196], ext: [[46, 168], [34, 142], [28, 118]], fold: [[64, 172], [80, 158], [96, 150]] },
    index: { base: [74, 124], ext: [[70, 88], [68, 62], [66, 38]], fold: [[72, 106], [76, 126], [80, 140]] },
    middle: { base: [98, 116], ext: [[98, 76], [98, 48], [98, 24]], fold: [[98, 98], [99, 120], [100, 136]] },
    ring: { base: [121, 120], ext: [[124, 84], [126, 60], [128, 40]], fold: [[121, 102], [122, 122], [121, 136]] },
    pinky: { base: [141, 132], ext: [[147, 104], [150, 86], [153, 70]], fold: [[141, 116], [140, 132], [138, 142]] },
  };
  const ORDER = ["thumb", "index", "middle", "ring", "pinky"];
  const NAMES = { thumb: "엄지", index: "검지", middle: "중지", ring: "약지", pinky: "새끼" };
  const COL = { open: "#59e6ff", folded: "#5a80b3", amber: "#ffbf4d", palm: "rgba(89,230,255,.6)" };

  // 'OK' 손 모양(확대·축소): g는 엄지·검지 간격 (0 붙음 ~ 1 벌림)
  const pinchPos = (g) => ({
    index: [[68, 92 - 4 * g], [58, 100 - 12 * g], [52, 118 - 30 * g]],
    thumb: [[48, 166], [40, 146], [44, 128 + 6 * g]],
  });

  const POSES = {
    pointer: { thumb: 0, index: 0, middle: 1, ring: 1, pinky: 1 },
    precision: { thumb: 1, index: 0, middle: 1, ring: 1, pinky: 1 },
    fist: { thumb: 0.85, index: 1, middle: 1, ring: 1, pinky: 1 },
    palm: { thumb: 0, index: 0, middle: 0, ring: 0, pinky: 0 },
    two: { thumb: 0.5, index: 0, middle: 0, ring: 1, pinky: 1 },
    pinch: { thumb: 0, index: 0, middle: 0, ring: 0, pinky: 0, pinch: 1 },
    grip: { thumb: 0.6, index: 0.72, middle: 0.8, ring: 0.85, pinky: 0.88 },
  };

  function computeJoints(state) {
    const out = {};
    const pp = pinchPos(state.gap || 0);
    for (const f of ORDER) {
      const d = FINGERS[f];
      const c = clamp(state[f]);
      let pts = d.ext.map((p, i) => [lerp(p[0], d.fold[i][0], c), lerp(p[1], d.fold[i][1], c)]);
      if (state.pinch && pp[f]) pts = pts.map((p, i) => [lerp(p[0], pp[f][i][0], state.pinch), lerp(p[1], pp[f][i][1], state.pinch)]);
      out[f] = [d.base, ...pts];
    }
    return out;
  }

  class HandView {
    constructor(svg, { tipRing = true, drawIn = false } = {}) {
      this.svg = svg;
      this.state = { ...POSES.pointer, pinch: 0, gap: 0.5 };
      this.target = { ...this.state };
      this.g = document.createElementNS(SVGNS, "g");
      svg.appendChild(this.g);
      this.segs = [];
      const seg = (key, color) => {
        const glow = this.line("bone glow", color);
        const core = this.line("bone core", color);
        this.segs.push({ key, glow, core });
      };
      // 손바닥
      ["w-t", "w-p", "t-i", "i-m", "m-r", "r-p"].forEach((k) => seg(k, COL.palm));
      for (const f of ORDER) for (let i = 0; i < 3; i++) seg(`${f}${i}`, COL.open);
      this.joints = [];
      for (let i = 0; i < 21; i++) {
        const c = document.createElementNS(SVGNS, "circle");
        c.setAttribute("class", "joint");
        c.setAttribute("r", i === 0 ? 4 : 3);
        this.g.appendChild(c);
        this.joints.push(c);
      }
      if (tipRing) {
        this.ring = document.createElementNS(SVGNS, "circle");
        this.ring.setAttribute("class", "tip-ring");
        this.ring.setAttribute("r", 9);
        this.dot = document.createElementNS(SVGNS, "circle");
        this.dot.setAttribute("class", "tip-dot");
        this.dot.setAttribute("r", 4);
        this.g.append(this.ring, this.dot);
      }
      this.render();
      if (drawIn && !reduce) this.drawIn();
    }
    line(cls, color) {
      const l = document.createElementNS(SVGNS, "line");
      l.setAttribute("class", cls);
      l.setAttribute("stroke", color);
      this.g.appendChild(l);
      return l;
    }
    drawIn() {
      this.svg.classList.add("draw");
      this.segs.forEach((s, i) => {
        for (const el of [s.glow, s.core]) {
          const len = Math.hypot(el.x2.baseVal.value - el.x1.baseVal.value, el.y2.baseVal.value - el.y1.baseVal.value) + 1;
          el.style.setProperty("--len", len.toFixed(1));
          el.style.animationDelay = `${0.15 + i * 0.05}s`;
        }
      });
      this.joints.forEach((j, i) => (j.style.animationDelay = `${0.6 + i * 0.04}s`));
      setTimeout(() => this.svg.classList.remove("draw"), 3200);
    }
    set(pose, extra = {}) { this.target = { ...this.target, pinch: 0, ...POSES[pose], ...extra }; }
    step(dt) {
      const k = 1 - Math.exp(-dt * 10);
      for (const key of Object.keys(this.target)) this.state[key] = lerp(this.state[key] ?? 0, this.target[key], k);
    }
    fingerColor(f) {
      const c = this.state[f];
      if (f === "thumb") return c < 0.35 ? COL.open : c > 0.65 ? COL.folded : COL.amber;
      return c < 0.3 ? COL.open : c > 0.7 ? COL.folded : COL.amber;
    }
    render() {
      const J = computeJoints(this.state);
      const pts = { w: WRIST, t: J.thumb[0], i: J.index[0], m: J.middle[0], r: J.ring[0], p: J.pinky[0] };
      const set = (el, a, b) => { el.setAttribute("x1", a[0]); el.setAttribute("y1", a[1]); el.setAttribute("x2", b[0]); el.setAttribute("y2", b[1]); };
      let n = 0;
      for (const k of ["w-t", "w-p", "t-i", "i-m", "m-r", "r-p"]) {
        const [a, b] = k.split("-");
        const s = this.segs[n++];
        set(s.glow, pts[a], pts[b]); set(s.core, pts[a], pts[b]);
      }
      for (const f of ORDER) {
        const color = this.fingerColor(f);
        for (let i = 0; i < 3; i++) {
          const s = this.segs[n++];
          set(s.glow, J[f][i], J[f][i + 1]); set(s.core, J[f][i], J[f][i + 1]);
          s.glow.setAttribute("stroke", color); s.core.setAttribute("stroke", color);
        }
      }
      const all = [WRIST, ...ORDER.flatMap((f) => J[f])];
      all.forEach((p, i) => { this.joints[i].setAttribute("cx", p[0]); this.joints[i].setAttribute("cy", p[1]); });
      this.tip = J.index[3];
      if (this.ring) {
        for (const el of [this.ring, this.dot]) { el.setAttribute("cx", this.tip[0]); el.setAttribute("cy", this.tip[1]); }
        const show = this.state.index < 0.4 && !this.state.pinch;
        this.ring.style.opacity = this.dot.style.opacity = show ? 1 : 0;
      }
    }
    move(x, y, rot = 0) { this.g.setAttribute("transform", `translate(${x} ${y}) rotate(${rot} 100 150)`); }
  }

  /* ================= 첫 화면 ================= */
  function heroHand() {
    const svg = $("#heroHand");
    const hand = new HandView(svg, { drawIn: true });
    // 커서 (손끝 옆을 따라다님)
    const cur = document.createElementNS(SVGNS, "g");
    cur.innerHTML = '<path d="M0 0v26l7-6.5 5 11 5-2.2-5-10.8h9.5z" fill="#fff" stroke="#0e1338" stroke-width="2" stroke-linejoin="round"/>';
    const trail = document.createElementNS(SVGNS, "polyline");
    trail.setAttribute("fill", "none");
    trail.setAttribute("stroke", "url(#trailG)");
    trail.setAttribute("stroke-width", "3");
    trail.setAttribute("stroke-linecap", "round");
    svg.insertAdjacentHTML("afterbegin", '<defs><linearGradient id="trailG" x1="0" x2="1"><stop offset="0" stop-color="#4fd1ff" stop-opacity="0"/><stop offset="1" stop-color="#4fd1ff" stop-opacity=".8"/></linearGradient></defs>');
    svg.append(trail, cur);
    const pts = [];
    const title = $(".hud-a .hud-title");
    const shape = $(".hud-a span");
    const stage = $("#heroStage");
    let mx = 0, my = 0;
    stage.addEventListener("pointermove", (e) => {
      const r = stage.getBoundingClientRect();
      mx = (e.clientX - r.left) / r.width - 0.5;
      my = (e.clientY - r.top) / r.height - 0.5;
    });
    stage.addEventListener("pointerleave", () => { mx = my = 0; });

    let last = performance.now(), t0 = last, precise = false;
    const tick = (now) => {
      const dt = Math.min(0.05, (now - last) / 1000); last = now;
      const t = (now - t0) / 1000;
      // 6초마다 2초 동안 엄지를 접어 정밀 모드를 보여 준다
      const p = (t % 8) > 5.6 && t > 3;
      if (p !== precise) {
        precise = p;
        hand.set(p ? "precision" : "pointer");
        title.textContent = p ? "정밀 포인터" : "포인터";
        title.style.color = p ? "var(--pink)" : "var(--cyan)";
        shape.textContent = p ? "손 모양: 검지 · 정밀 (느리게)" : "손 모양: 검지";
      }
      hand.step(dt);
      const sp = precise ? 0.3 : 1;
      const ox = Math.sin(t * 0.9) * 14 + Math.sin(t * 0.37) * 6;
      const oy = Math.cos(t * 0.7) * 8;
      hand.move(ox, oy, Math.sin(t * 0.6) * 4);
      hand.render();
      const cx = 118 + ox * 1.6 * sp + mx * 20, cy = 18 + oy * 1.6 * sp + my * 14;
      cur.setAttribute("transform", `translate(${cx} ${cy})`);
      pts.push([cx, cy]); if (pts.length > 26) pts.shift();
      trail.setAttribute("points", pts.map((q) => q.join(",")).join(" "));
      svg.style.transform = `rotateY(${mx * 14}deg) rotateX(${-my * 10}deg)`;
      requestAnimationFrame(tick);
    };
    if (reduce) { hand.move(0, 0); hand.render(); cur.setAttribute("transform", "translate(118 18)"); return; }
    requestAnimationFrame(tick);
  }

  /* ================= 배경 별자리 ================= */
  function field() {
    if (reduce) return;
    const cv = $("#field"), ctx = cv.getContext("2d");
    let W, H, dpr, pts = [];
    const mouse = { x: -9999, y: -9999 };
    const resize = () => {
      dpr = Math.min(2, window.devicePixelRatio || 1);
      W = cv.width = innerWidth * dpr; H = cv.height = innerHeight * dpr;
      const n = Math.round(Math.min(90, (innerWidth * innerHeight) / 18000));
      pts = Array.from({ length: n }, () => ({ x: Math.random() * W, y: Math.random() * H, vx: (Math.random() - 0.5) * 0.15 * dpr, vy: (Math.random() - 0.5) * 0.15 * dpr, r: (Math.random() * 1.4 + 0.4) * dpr }));
    };
    resize(); addEventListener("resize", resize);
    addEventListener("pointermove", (e) => { mouse.x = e.clientX * dpr; mouse.y = e.clientY * dpr; });
    const link = 130;
    const draw = () => {
      ctx.clearRect(0, 0, W, H);
      for (const p of pts) {
        p.x += p.vx; p.y += p.vy;
        if (p.x < 0 || p.x > W) p.vx *= -1;
        if (p.y < 0 || p.y > H) p.vy *= -1;
        const dx = p.x - mouse.x, dy = p.y - mouse.y, d = Math.hypot(dx, dy);
        if (d < 160 * dpr) { p.x += (dx / d) * 0.6; p.y += (dy / d) * 0.6; }
      }
      for (let i = 0; i < pts.length; i++) {
        const a = pts[i];
        for (let j = i + 1; j < pts.length; j++) {
          const b = pts[j], d = Math.hypot(a.x - b.x, a.y - b.y);
          if (d < link * dpr) {
            ctx.strokeStyle = `rgba(127,227,255,${(1 - d / (link * dpr)) * 0.18})`;
            ctx.lineWidth = dpr * 0.8;
            ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
          }
        }
        ctx.fillStyle = "rgba(190,230,255,.7)";
        ctx.beginPath(); ctx.arc(a.x, a.y, a.r, 0, Math.PI * 2); ctx.fill();
      }
      requestAnimationFrame(draw);
    };
    requestAnimationFrame(draw);
  }

  /* ================= 글자 나눠 올리기 ================= */
  function splitText() {
    $$(".split").forEach((el, k) => {
      const text = el.textContent;
      el.textContent = "";
      [...text].forEach((ch, i) => {
        const s = document.createElement("span");
        s.className = "ch";
        s.textContent = ch === " " ? " " : ch;
        s.style.transitionDelay = `${0.1 + k * 0.25 + i * 0.045}s`;
        el.appendChild(s);
      });
      requestAnimationFrame(() => requestAnimationFrame(() => el.classList.add("in")));
    });
  }

  /* ================= 스크롤 등장 ================= */
  function reveals() {
    const els = $$(".reveal");
    // 같은 부모 안에서 차례로 늦게
    els.forEach((el) => {
      const sib = Array.from(el.parentElement.children).filter((c) => c.classList.contains("reveal"));
      const i = sib.indexOf(el);
      if (!el.style.getPropertyValue("--d")) el.style.setProperty("--d", `${Math.min(i, 6) * 0.09}s`);
    });
    if (reduce || !("IntersectionObserver" in window)) { els.forEach((e) => e.classList.add("in")); return; }
    const io = new IntersectionObserver((ents) => ents.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); } }), { threshold: 0.15, rootMargin: "0px 0px -6% 0px" });
    els.forEach((e) => io.observe(e));
  }

  /* ================= 상단, 빛, 버튼, 카드 ================= */
  function chrome() {
    const nav = $(".nav");
    const links = $$(".nav nav a");
    const sections = links.map((a) => $(a.getAttribute("href")));
    const onScroll = () => {
      nav.classList.toggle("scrolled", scrollY > 30);
      let cur = -1;
      sections.forEach((s, i) => { if (s && s.getBoundingClientRect().top < innerHeight * 0.4) cur = i; });
      links.forEach((a, i) => a.classList.toggle("active", i === cur));
    };
    addEventListener("scroll", onScroll, { passive: true }); onScroll();
    if (reduce) return;

    const glow = $(".cursor-glow");
    let gx = -999, gy = -999, tx = -999, ty = -999;
    addEventListener("pointermove", (e) => { tx = e.clientX; ty = e.clientY; });
    const loop = () => { gx = lerp(gx, tx, 0.12); gy = lerp(gy, ty, 0.12); glow.style.transform = `translate3d(${gx}px,${gy}px,0)`; requestAnimationFrame(loop); };
    loop();

    $$(".magnetic").forEach((b) => {
      b.addEventListener("pointermove", (e) => {
        const r = b.getBoundingClientRect();
        b.style.transform = `translate(${(e.clientX - r.left - r.width / 2) * 0.25}px, ${(e.clientY - r.top - r.height / 2) * 0.35}px)`;
      });
      b.addEventListener("pointerleave", () => (b.style.transform = ""));
    });

    $$(".tilt").forEach((c) => {
      c.addEventListener("pointermove", (e) => {
        const r = c.getBoundingClientRect();
        const x = (e.clientX - r.left) / r.width, y = (e.clientY - r.top) / r.height;
        c.style.transform = `perspective(900px) rotateX(${(0.5 - y) * 8}deg) rotateY(${(x - 0.5) * 10}deg) translateY(-4px)`;
        c.style.setProperty("--mx", `${x * 100}%`); c.style.setProperty("--my", `${y * 100}%`);
      });
      c.addEventListener("pointerleave", () => (c.style.transform = ""));
    });
  }

  /* ================= 제스처 스튜디오 ================= */
  function studio() {
    const screen = $("#screen");
    const cursor = $("#mouseCursor");
    const desks = $("#desktops");
    const rows = $("#scrollRows");
    const mc = $("#mc");
    const toast = $("#toast");
    const target = $("#target");
    const tabs = $("#gestureTabs");
    const prog = $("#studioProgress");
    const gTitle = $("#guideTitle"), gShape = $("#guideShape"), gDesc = $("#guideDesc"), fingers = $("#fingers");
    for (let i = 0; i < 40; i++) rows.appendChild(document.createElement("div"));
    const hand = new HandView($("#guideHand"));
    const fEls = ORDER.map((f) => { const s = document.createElement("span"); s.textContent = NAMES[f]; fingers.appendChild(s); return s; });

    // 각 제스처: 손 모양, 가이드 글씨, 그리고 시간 t(0~1)에 따른 움직임
    const G = [
      { id: "pointer", tab: "포인터", c: "#4fd1ff", title: "포인터", shape: "검지", pose: "pointer",
        desc: "검지만 펴고 손을 움직이면 트랙패드처럼 따라옵니다. Option을 누른 순간의 손 위치가 기준입니다.",
        run(t, s) { const a = t * Math.PI * 2; s.hand(Math.sin(a) * 22, Math.sin(a * 2) * 10); s.cur(0.45 + Math.sin(a) * 0.28, 0.5 + Math.sin(a * 2) * 0.2); } },
      { id: "precision", tab: "정밀 모드", c: "#ff8cd9", title: "정밀 포인터", shape: "검지 · 정밀 (느리게)", pose: "precision", gc: "#ff8cd9",
        desc: "검지로 가리키는 중에 엄지를 접으면 커서가 30% 속도로 느려집니다. 작은 버튼을 누를 때 씁니다.",
        run(t, s) { const k = easeInOut(clamp(t * 1.4)); s.hand(lerp(-20, 22, k), lerp(8, -4, k)); s.cur(lerp(0.58, 0.79, k), lerp(0.46, 0.4, k), true); s.hit(t > 0.72); } },
      { id: "hold", tab: "커서 멈춤", c: "#e8eeff", title: "커서 멈춤", shape: "주먹", pose: "fist", gc: "#eaf0ff",
        desc: "주먹·손바닥·두 손가락이면 커서가 그 자리에 섭니다. 주먹 쥐고 손을 옮긴 뒤 다시 검지를 펴면 거기서 이어집니다.",
        run(t, s) { const a = t * Math.PI * 2; s.hand(Math.sin(a) * 26, Math.cos(a) * 8); s.cur(0.5, 0.5); s.held(true); } },
      { id: "swipe", tab: "데스크탑 넘기기", c: "#5cf2a0", title: "손바닥 넘기는 중", shape: "손바닥", pose: "palm", gc: "#5cf2a0",
        desc: "다섯 손가락을 편 손바닥을 옆으로 휙 넘기면 데스크탑을 넘깁니다. 0.35초 안에 화면 폭의 12% 이상 움직여야 합니다.",
        run(t, s) { const k = easeInOut(seg(t, 0.25, 0.42)); const back = easeInOut(seg(t, 0.62, 0.95)); s.hand(lerp(lerp(28, -34, k), 28, back), 0); s.desk(t > 0.38 && t < 0.92 ? 1 : 0); s.toast(t > 0.38 && t < 0.62 ? "데스크탑 →" : ""); s.cur(0.5, 0.5); s.held(true); } },
      { id: "mission", tab: "Mission Control", c: "#5cf2a0", title: "손바닥 넘기는 중", shape: "손바닥", pose: "palm", gc: "#5cf2a0",
        desc: "편 손바닥을 위로 휙 올리면 Mission Control, 아래로 내리면 지금 앱의 창 모아 보기입니다.",
        run(t, s) { const up = easeInOut(seg(t, 0.15, 0.3)), dn = easeInOut(seg(t, 0.55, 0.7)); s.hand(0, lerp(lerp(16, -24, up), 16, dn)); s.mc(t > 0.28 && t < 0.55 ? "on" : t > 0.68 && t < 0.92 ? "windows" : ""); s.toast(t > 0.28 && t < 0.42 ? "Mission Control" : t > 0.68 && t < 0.82 ? "앱 창 보기" : ""); s.cur(0.5, 0.5); s.held(true); } },
      { id: "scroll", tab: "스크롤", c: "#4fd1ff", title: "스크롤", shape: "두 손가락", pose: "two",
        desc: "검지와 중지만 펴고 손을 위아래로 움직이면 움직인 만큼 부드럽게 스크롤합니다. 그동안 커서는 멈춰 있습니다.",
        run(t, s) { const y = Math.sin(t * Math.PI * 2) * 20; s.hand(0, y); s.scroll((Math.sin(t * Math.PI * 2 - Math.PI / 2) + 1) * 110); s.cur(0.33, 0.5); s.held(true); } },
      { id: "back", tab: "뒤로 / 앞으로", c: "#4fd1ff", title: "두 손가락 넘기는 중", shape: "두 손가락", pose: "two",
        desc: "두 손가락 손을 오른쪽으로 휙 넘기면 뒤로(⌘[), 왼쪽이면 앞으로(⌘])입니다. 느리게 움직이면 그냥 가로 스크롤입니다.",
        run(t, s) { const r = easeInOut(seg(t, 0.15, 0.27)), l = easeInOut(seg(t, 0.58, 0.7)); s.hand(lerp(lerp(-10, 30, r), -30, l), 0); s.toast(t > 0.25 && t < 0.48 ? "← 뒤로" : t > 0.68 && t < 0.9 ? "앞으로 →" : ""); s.cur(0.5, 0.5); s.held(true); } },
      { id: "zoom", tab: "확대·축소 (실험)", c: "#ffbf4d", title: "확대·축소", shape: "OK 손 모양", pose: "pinch", gc: "#ffbf4d",
        desc: "'OK' 손 모양에서 엄지·검지를 벌리면 확대, 오므리면 축소. 기본으로 꺼져 있는 실험 기능입니다.",
        run(t, s) { const g = (Math.sin(t * Math.PI * 2 - Math.PI / 2) + 1) / 2; s.gap(g); s.hand(0, 0); s.zoom(1 + g * 0.18); s.toast(t > 0.2 && t < 0.42 ? "확대" : t > 0.7 && t < 0.92 ? "축소" : ""); s.cur(0.5, 0.5); s.held(true); } },
    ];
    function seg(t, a, b) { return clamp((t - a) / (b - a)); }

    // 탭
    const tabEls = G.map((g, i) => {
      const b = document.createElement("button");
      b.type = "button"; b.className = "tab"; b.setAttribute("role", "tab");
      b.style.setProperty("--c", g.c);
      b.innerHTML = `<i></i>${g.tab}`;
      b.addEventListener("click", () => select(i, true));
      tabs.appendChild(b);
      return b;
    });

    const DUR = 4.8;
    let cur = 0, t0 = performance.now(), last = t0, running = false, userPicked = 0;
    let cx = 0.45, cy = 0.5;
    const frame = { hx: 0, hy: 0 };
    const api = {
      hand(x, y) { frame.hx = x; frame.hy = y; },
      cur(x, y, slow = false) { frame.cx = x; frame.cy = y; frame.slow = slow; },
      held(v) { frame.held = v; },
      desk(i) { frame.desk = i; },
      scroll(px) { frame.scroll = px; },
      mc(v) { frame.mc = v; },
      toast(s) { frame.toast = s; },
      hit(v) { frame.hit = v; },
      gap(g) { frame.gap = g; },
      zoom(z) { frame.zoom = z; },
    };

    function select(i, byUser) {
      cur = i; t0 = performance.now();
      if (byUser) userPicked = performance.now();
      const g = G[i];
      tabEls.forEach((b, k) => b.setAttribute("aria-selected", k === i ? "true" : "false"));
      hand.set(g.pose, g.pose === "pinch" ? { gap: 0 } : {});
      gTitle.textContent = g.title; gTitle.style.setProperty("--gc", g.gc || "#4fd1ff");
      gShape.textContent = `손 모양: ${g.shape}`;
      gDesc.textContent = g.desc;
      $("#screenTitle").textContent = g.tab;
    }
    select(0);

    let lastToast = "";
    const tick = (now) => {
      if (!running) return;
      const dt = Math.min(0.05, (now - last) / 1000); last = now;
      let t = (now - t0) / 1000 / DUR;
      // 사용자가 고른 뒤 12초 동안은 같은 제스처를 되풀이
      if (t >= 1) {
        if (now - userPicked < 12000) { t0 = now; t = 0; } else { select((cur + 1) % G.length); t = 0; }
      }
      Object.assign(frame, { held: false, desk: 0, scroll: 0, mc: "", toast: "", hit: false, gap: null, zoom: 1, slow: false });
      G[cur].run(t, api);
      if (frame.gap != null) hand.target.gap = frame.gap;
      hand.step(dt);
      hand.move(frame.hx, frame.hy);
      hand.render();
      // 손가락 줄 색
      ORDER.forEach((f, i) => (fEls[i].style.color = hand.fingerColor(f)));
      // 커서는 부드럽게 따라감
      const k = 1 - Math.exp(-dt * (frame.slow ? 6 : 14));
      cx = lerp(cx, frame.cx, k); cy = lerp(cy, frame.cy, k);
      const W = screen.clientWidth, H = screen.clientHeight;
      cursor.style.transform = `translate(${cx * W}px, ${cy * H}px)`;
      cursor.classList.toggle("slow", frame.slow);
      cursor.classList.toggle("held", frame.held);
      desks.style.transform = `translateX(${-50 * frame.desk}%) scale(${frame.zoom})`;
      desks.style.transformOrigin = frame.desk ? "" : "30% 50%";
      rows.style.transform = `translateY(${-frame.scroll}px)`;
      mc.className = "mc" + (frame.mc ? " on" + (frame.mc === "windows" ? " windows" : "") : "");
      target.classList.toggle("hit", frame.hit);
      if (frame.toast !== lastToast) { lastToast = frame.toast; if (frame.toast) toast.textContent = frame.toast; toast.classList.toggle("on", !!frame.toast); }
      prog.style.width = `${clamp(t) * 100}%`;
      requestAnimationFrame(tick);
    };
    const start = () => { if (!running && !reduce) { running = true; last = performance.now(); requestAnimationFrame(tick); } };
    const stop = () => { running = false; };
    if (reduce) { hand.render(); ORDER.forEach((f, i) => (fEls[i].style.color = hand.fingerColor(f))); return; }
    new IntersectionObserver((e) => (e[0].isIntersecting ? start() : stop()), { threshold: 0.1 }).observe($(".studio"));
  }

  /* ================= 키 누르기 ================= */
  function keys() {
    if (reduce) return;
    const cards = $$(".keycard");
    const seq = {
      opt: [[0, [0]], [1600, []]],
      cmd: [[0, [0]], [500, [0, 1]], [900, [0]], [1300, [0, 1]], [1700, [0]], [2100, []]],
      ctrl: [[0, [0]], [600, [0, 1]], [1100, [0]], [1700, []]],
    };
    let timers = [];
    const play = () => {
      cards.forEach((c, ci) => {
        const ks = $$(".k", c);
        (seq[c.dataset.combo] || []).forEach(([at, down]) => {
          timers.push(setTimeout(() => ks.forEach((k, i) => k.classList.toggle("down", down.includes(i))), at + ci * 700));
        });
      });
    };
    let iv = null;
    new IntersectionObserver((e) => {
      if (e[0].isIntersecting && !iv) { play(); iv = setInterval(play, 4200); }
      else if (!e[0].isIntersecting && iv) { clearInterval(iv); iv = null; timers.forEach(clearTimeout); timers = []; }
    }, { threshold: 0.3 }).observe($(".keys"));
  }

  /* ================= 물건 스위치 ================= */
  function objectSwitch() {
    const stage = $(".obj-stage");
    const hand = new HandView($("#objHand"), { tipRing: false });
    hand.set("palm");
    const pen = $("#pen"), meter = $("#objMeter"), state = $("#objState");
    const AWAY = "translate(330%, -6%) rotate(24deg)";
    const HELD = "translate(-10%, 26%) rotate(-38deg)";
    pen.style.transform = AWAY;
    hand.render();
    if (reduce) return;
    let running = false, last = 0, t0 = 0;
    const CYCLE = 7;
    const tick = (now) => {
      if (!running) return;
      const dt = Math.min(0.05, (now - last) / 1000); last = now;
      const t = ((now - t0) / 1000) % CYCLE;
      const holding = t > 1.2 && t < 4.8;
      pen.style.transform = holding ? HELD : AWAY;
      hand.set(holding && t > 1.7 ? "grip" : "palm");
      meter.style.left = holding && t > 1.9 ? "18%" : "80%";
      // 켜지기: 0.35초 간격으로 두 번 알아본 뒤 / 꺼지기: 놓고 1초 뒤
      const on = (t > 2.6 && t < 5.8);
      state.textContent = on ? "켜짐" : "꺼짐";
      state.className = on ? "on" : "off";
      stage.classList.toggle("on", on);
      hand.step(dt);
      hand.move(0, Math.sin(now / 900) * 3);
      hand.render();
      requestAnimationFrame(tick);
    };
    new IntersectionObserver((e) => {
      if (e[0].isIntersecting && !running) { running = true; last = t0 = performance.now(); requestAnimationFrame(tick); }
      else if (!e[0].isIntersecting) running = false;
    }, { threshold: 0.2 }).observe(stage);
  }

  /* ================= 영상, 복사 ================= */
  function misc() {
    const v = $(".video-frame video");
    if (v && "IntersectionObserver" in window) {
      new IntersectionObserver((e) => { if (e[0].isIntersecting) v.play().catch(() => {}); else v.pause(); }, { threshold: 0.25 }).observe(v);
    }
    const btn = $("#copyBtn");
    btn.addEventListener("click", async () => {
      const text = $("#termCode").innerText.split("\n").filter((l) => l.trim() && !l.trim().startsWith("#")).join("\n");
      try { await navigator.clipboard.writeText(text); btn.textContent = "복사됨"; btn.classList.add("done"); }
      catch { btn.textContent = "직접 복사해 주세요"; }
      setTimeout(() => { btn.textContent = "복사"; btn.classList.remove("done"); }, 1800);
    });
  }

  splitText();
  reveals();
  chrome();
  heroHand();
  field();
  studio();
  keys();
  objectSwitch();
  misc();
})();
