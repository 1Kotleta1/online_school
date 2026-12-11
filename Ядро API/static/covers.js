/* «Вектор» — иллюстрации сайта. Рисуются кодом (SVG → data:URI), поэтому у каждого курса своя обложка:
   сюжет зависит от темы курса, сезон/уровень/учебный год — от названия, палитра — от номера курса.
   Внешних картинок нет; CSP разрешает только img-src 'self' data:. */
"use strict";

const Covers = (() => {
  // спокойные «бумажные» палитры: фон, второй фон, основной, акцент, тёмный, бумага
  const PAL = [
    { bg: "#e2e9ff", bg2: "#ccd8ff", main: "#3346d3", acc: "#ffc23c", ink: "#1d2146", paper: "#ffffff" },
    { bg: "#ffe6db", bg2: "#ffcfbc", main: "#e8573a", acc: "#2b3a67", ink: "#3a1c14", paper: "#fffaf7" },
    { bg: "#d9f2e7", bg2: "#c0e8d6", main: "#17936b", acc: "#ffb020", ink: "#123a2c", paper: "#ffffff" },
    { bg: "#fff1c9", bg2: "#ffe49e", main: "#d48f00", acc: "#3346d3", ink: "#3b2a00", paper: "#fffdf6" },
    { bg: "#ece4ff", bg2: "#dccfff", main: "#6c46d6", acc: "#ff8a5c", ink: "#25174d", paper: "#ffffff" },
    { bg: "#dbf0ff", bg2: "#c2e4ff", main: "#127fcc", acc: "#ff5c7c", ink: "#0d2a40", paper: "#ffffff" },
    { bg: "#f6e8d5", bg2: "#edd5b8", main: "#b55d22", acc: "#2f6b52", ink: "#3a2412", paper: "#fffaf3" },
    { bg: "#d6f1f0", bg2: "#b9e7e5", main: "#0d8587", acc: "#f25c54", ink: "#0b3132", paper: "#ffffff" },
    { bg: "#ffe3ec", bg2: "#ffcadb", main: "#d63e73", acc: "#2f4bd1", ink: "#401226", paper: "#fffafc" },
    { bg: "#e9f3d6", bg2: "#d7eab6", main: "#5b8f1d", acc: "#e8573a", ink: "#25350c", paper: "#fffff8" },
  ];
  const GREEN = "#3fa45b";
  const hash = (str) => { let x = 2166136261; for (const ch of String(str)) { x ^= ch.codePointAt(0); x = Math.imul(x, 16777619); } return x >>> 0; };
  function rng(seed) { let s = (seed >>> 0) || 7; return () => ((s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 4294967296); }
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const uri = (svg) => "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
  const doc = (w, h, body) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}">${body}</svg>`;
  const FONT = `font-family="Segoe UI, Arial, sans-serif"`;
  const cache = new Map();
  const memo = (key, fn) => { if (!cache.has(key)) cache.set(key, fn()); return cache.get(key); };

  // ------------------------------------------------------------------ детали
  function windowFrame(p, x, y, w, hgt, dark) {
    return `<rect x="${x + 6}" y="${y + 8}" width="${w}" height="${hgt}" rx="14" fill="${p.ink}" opacity=".12"/>` +
      `<rect x="${x}" y="${y}" width="${w}" height="${hgt}" rx="14" fill="${dark ? p.ink : p.paper}"/>` +
      `<path d="M${x} ${y + 14}a14 14 0 0 1 14-14h${w - 28}a14 14 0 0 1 14 14v12H${x}z" fill="${dark ? "#00000033" : p.bg2}"/>` +
      [0, 1, 2].map((i) => `<circle cx="${x + 16 + i * 13}" cy="${y + 13}" r="4" fill="${[p.main, p.acc, dark ? p.paper : p.ink][i]}" opacity="${i === 2 ? .35 : 1}"/>`).join("");
  }
  function codeLines(p, r, x, y, w, n, dark) {
    let out = ""; let indent = 0;
    for (let i = 0; i < n; i++) {
      indent = i === 0 ? 0 : Math.max(0, Math.min(2, indent + (r() < .35 ? 1 : r() < .5 ? -1 : 0)));
      let cx = x + indent * 18;
      const parts = 1 + Math.floor(r() * 3);
      for (let k = 0; k < parts && cx < x + w - 20; k++) {
        const len = Math.min(18 + Math.floor(r() * 60), x + w - cx);
        const color = k === 0 ? (r() < .5 ? p.main : p.acc) : (dark ? p.paper : p.ink);
        out += `<rect x="${cx}" y="${y + i * 17}" width="${len}" height="8" rx="4" fill="${color}" opacity="${k === 0 ? 1 : .28}"/>`;
        cx += len + 8;
      }
    }
    return out;
  }
  function gear(cx, cy, R, teeth, fill, hole) {
    const pts = [];
    for (let i = 0; i < teeth * 4; i++) {
      const a = (i / (teeth * 4)) * Math.PI * 2;
      const rr = i % 4 < 2 ? R : R * .78;
      pts.push(`${(cx + Math.cos(a) * rr).toFixed(1)},${(cy + Math.sin(a) * rr).toFixed(1)}`);
    }
    return `<polygon points="${pts.join(" ")}" fill="${fill}"/><circle cx="${cx}" cy="${cy}" r="${R * .32}" fill="${hole}"/>`;
  }
  const leaf = (x, y, rot, color, s = 1) => `<g transform="translate(${x} ${y}) rotate(${rot}) scale(${s})"><path d="M0 0C6-9 20-9 26 0C20 9 6 9 0 0z" fill="${color}"/><path d="M2 0H22" stroke="#00000022" stroke-width="1.5"/></g>`;
  const flake = (x, y, s, color) => `<g stroke="${color}" stroke-width="2.4" stroke-linecap="round">` +
    [0, 60, 120].map((a) => `<path d="M${x} ${y - s}V${y + s}" transform="rotate(${a} ${x} ${y})"/>`).join("") + `</g>`;
  function sun(x, y, R, color) {
    let rays = "";
    for (let i = 0; i < 10; i++) rays += `<path d="M${x} ${y - R - 7}V${y - R - 17}" transform="rotate(${i * 36} ${x} ${y})"/>`;
    return `<g stroke="${color}" stroke-width="4" stroke-linecap="round">${rays}</g><circle cx="${x}" cy="${y}" r="${R}" fill="${color}"/>`;
  }
  const rocket = (x, y, p) => `<g transform="translate(${x} ${y}) rotate(35)">` +
    `<path d="M-8 26q8 18 16 0z" fill="${p.acc}"/><path d="M0-34C14-22 14 6 10 26H-10C-14 6-14-22 0-34z" fill="${p.paper}" stroke="${p.ink}" stroke-width="2.5"/>` +
    `<circle cx="0" cy="-8" r="6" fill="${p.main}"/><path d="M-10 10l-10 16h10zM10 10l10 16H10z" fill="${p.main}"/></g>`;
  const chip = (x, y, text, bg, fg) => {
    const w = 16 + text.length * 8.6;
    return `<rect x="${x}" y="${y}" width="${w}" height="26" rx="13" fill="${bg}"/><text x="${x + w / 2}" y="${y + 18}" text-anchor="middle" ${FONT} font-size="14" font-weight="700" fill="${fg}">${esc(text)}</text>`;
  };
  function dots(r, color, n, w, hgt) {
    let o = "";
    for (let i = 0; i < n; i++) o += `<circle cx="${(r() * w).toFixed(0)}" cy="${(r() * hgt).toFixed(0)}" r="${(1.5 + r() * 2.5).toFixed(1)}" fill="${color}" opacity=".5"/>`;
    return o;
  }

  // ------------------------------------------------------------------ сюжеты обложек (400×240)
  const MOTIFS = {
    python(p, r) {
      return windowFrame(p, 150, 42, 214, 150, true) + codeLines(p, r, 168, 84, 180, 6, true) +
        // дружелюбная змейка
        `<path d="M70 196c0-26 40-26 40-52s-40-26-40-52" fill="none" stroke="${p.main}" stroke-width="20" stroke-linecap="round"/>` +
        `<circle cx="70" cy="90" r="17" fill="${p.main}"/><circle cx="64" cy="86" r="5" fill="${p.paper}"/><circle cx="65" cy="86" r="2.4" fill="${p.ink}"/>` +
        `<path d="M54 98q-10 4-14 0" stroke="${p.acc}" stroke-width="3" fill="none" stroke-linecap="round"/>`;
    },
    web(p, r) {
      const cards = [0, 1, 2].map((i) => `<rect x="${170 + i * 62}" y="132" width="52" height="44" rx="8" fill="${[p.bg2, p.acc, p.bg2][i]}"/>`).join("");
      return windowFrame(p, 150, 34, 220, 164, false) +
        `<rect x="164" y="42" width="120" height="10" rx="5" fill="${p.paper}" opacity=".9"/>` +
        `<rect x="166" y="72" width="188" height="48" rx="10" fill="${p.main}"/><rect x="178" y="84" width="90" height="9" rx="4.5" fill="${p.paper}"/>` +
        `<rect x="178" y="100" width="60" height="7" rx="3.5" fill="${p.paper}" opacity=".6"/>` + cards +
        `<text x="78" y="150" text-anchor="middle" ${FONT} font-size="64" font-weight="800" fill="${p.main}">&lt;/&gt;</text>` +
        `<rect x="40" y="168" width="76" height="10" rx="5" fill="${p.acc}"/>`;
    },
    lang(p, r, info) {
      const lvl = info.level || "Aa";
      return `<path d="M150 50h170a18 18 0 0 1 18 18v52a18 18 0 0 1-18 18h-110l-26 22v-22h-34a18 18 0 0 1-18-18V68a18 18 0 0 1 18-18z" fill="${p.main}"/>` +
        `<text x="236" y="106" text-anchor="middle" ${FONT} font-size="30" font-weight="800" fill="${p.paper}">Hello!</text>` +
        `<path d="M230 140h112a16 16 0 0 1 16 16v30a16 16 0 0 1-16 16h-20v18l-20-18h-72a16 16 0 0 1-16-16v-30a16 16 0 0 1 16-16z" fill="${p.paper}"/>` +
        `<text x="286" y="179" text-anchor="middle" ${FONT} font-size="20" font-weight="700" fill="${p.ink}">Привет!</text>` +
        `<circle cx="82" cy="140" r="44" fill="${p.acc}"/><circle cx="82" cy="140" r="36" fill="none" stroke="${p.paper}" stroke-width="2" stroke-dasharray="4 5" opacity=".7"/>` +
        `<text x="82" y="152" text-anchor="middle" ${FONT} font-size="32" font-weight="800" fill="${p.paper}">${esc(lvl)}</text>`;
    },
    math(p, r) {
      let grid = "";
      for (let i = 0; i <= 10; i++) grid += `<path d="M${150 + i * 21} 40V200M150 ${40 + i * 16}H360" stroke="${p.bg2}" stroke-width="1.2"/>`;
      const a = .012 + r() * .01; const sx = 255 + (r() - .5) * 30;
      let d = "";
      for (let x = 160; x <= 350; x += 6) d += (d ? "L" : "M") + x + " " + Math.max(44, Math.min(196, 60 + a * (x - sx) * (x - sx))).toFixed(1);
      return `<rect x="144" y="34" width="222" height="172" rx="12" fill="${p.paper}"/>` + grid +
        `<path d="M150 182H360M171 40V200" stroke="${p.ink}" stroke-width="2" opacity=".55"/>` +
        `<path d="${d}" fill="none" stroke="${p.main}" stroke-width="4" stroke-linecap="round"/>` +
        `<circle cx="${sx}" cy="60" r="6" fill="${p.acc}" stroke="${p.paper}" stroke-width="2"/>` +
        `<path d="M40 196L120 196L40 96z" fill="${p.acc}"/><path d="M58 178L88 178L58 138z" fill="${p.bg}"/>` +
        `<text x="94" y="80" text-anchor="middle" ${FONT} font-size="30" font-weight="800" font-style="italic" fill="${p.main}">x²</text>`;
    },
    robot(p, r) {
      return gear(318, 82, 38, 9, p.acc, p.bg) + gear(352, 150, 24, 7, p.main, p.bg) +
        `<path d="M150 64V44" stroke="${p.ink}" stroke-width="5" stroke-linecap="round"/><circle cx="150" cy="40" r="8" fill="${p.acc}"/>` +
        `<rect x="92" y="64" width="116" height="92" rx="24" fill="${p.main}"/><rect x="108" y="84" width="84" height="44" rx="14" fill="${p.paper}"/>` +
        `<circle cx="132" cy="106" r="9" fill="${p.ink}"/><circle cx="168" cy="106" r="9" fill="${p.ink}"/><circle cx="135" cy="103" r="3" fill="${p.paper}"/><circle cx="171" cy="103" r="3" fill="${p.paper}"/>` +
        `<rect x="80" y="96" width="12" height="28" rx="6" fill="${p.ink}"/><rect x="208" y="96" width="12" height="28" rx="6" fill="${p.ink}"/>` +
        `<rect x="104" y="164" width="92" height="44" rx="14" fill="${p.ink}"/><circle cx="130" cy="186" r="7" fill="${p.acc}"/><rect x="146" y="180" width="36" height="12" rx="6" fill="${p.bg2}"/>`;
    },
    code(p, r) { return windowFrame(p, 90, 40, 240, 160, false) + codeLines(p, r, 110, 82, 200, 6, false); },
    book(p, r) {
      return `<path d="M200 70C170 52 120 50 90 60V190C120 180 170 182 200 200C230 182 280 180 310 190V60C280 50 230 52 200 70z" fill="${p.paper}" stroke="${p.ink}" stroke-width="3" stroke-linejoin="round"/>` +
        `<path d="M200 70V200" stroke="${p.ink}" stroke-width="3"/>` +
        [0, 1, 2, 3].map((i) => `<path d="M108 ${88 + i * 22}Q150 ${80 + i * 22} 186 ${92 + i * 22}M214 ${92 + i * 22}Q250 ${80 + i * 22} 292 ${88 + i * 22}" stroke="${i % 2 ? p.main : p.acc}" stroke-width="5" fill="none" stroke-linecap="round"/>`).join("");
    },
  };

  function info(c) {
    const t = String(c.title || "").toLowerCase(); const d = String(c.discipline || "").toLowerCase(); const both = t + " " + d;
    const motif = /python|питон/.test(t) ? "python" : /html|css|\bjs\b|javascript|веб|web|сайт/.test(t) ? "web"
      : /english|англ|немец|франц|испан|китай|язык/.test(both) ? "lang" : /матем|алгебр|геометр|огэ|егэ|физик/.test(both) ? "math"
      : /робот|arduino|инжен|электрон/.test(both) ? "robot" : /информ|программ|код/.test(both) ? "code" : "book";
    const season = /весн/.test(t) ? "spring" : /осен/.test(t) ? "autumn" : /зим/.test(t) ? "winter" : /летн/.test(t) ? "summer" : null;
    const level = (String(c.title || "").match(/\b([ABC][12])\b/) || [])[1] || null;
    const year = (String(c.title || "").match(/(20\d\d\/\d\d)/) || String(c.title || "").match(/(20\d\d)/) || [])[1] || null;
    return { motif, season, level, year, advanced: /продвинут|pro\b|advanced/.test(t) };
  }

  function seasonDecor(season, p, r) {
    if (season === "spring") return leaf(36, 222, -60, GREEN, 1.1) + leaf(40, 224, -120, GREEN, .9) + `<path d="M40 238V214" stroke="${GREEN}" stroke-width="3"/>` + leaf(370, 30, 20, GREEN, .8);
    if (season === "autumn") return [[40, 40, 30, "#e8742a"], [370, 214, -40, "#c9442b"], [24, 200, 70, "#e3a21a"], [380, 30, 120, "#e8742a"]].map(([x, y, a, col]) => leaf(x, y, a, col, 1)).join("");
    if (season === "winter") return flake(36, 36, 12, p.main) + flake(372, 212, 10, p.main) + flake(28, 196, 7, p.main) + flake(384, 34, 7, p.main);
    if (season === "summer") return sun(44, 44, 16, "#ffb81c");
    return "";
  }

  function course(c) {
    const id = Number(c.course_id) || hash(c.title);
    return memo("c" + id + c.title, () => {
      const p = PAL[(id - 1 + PAL.length * 10) % PAL.length];
      const r = rng(id * 7919 + hash(c.title));
      const i = info(c);
      const blobX = 230 + r() * 120; const blobY = 40 + r() * 140;
      let body = `<rect width="400" height="240" fill="${p.bg}"/><circle cx="${blobX.toFixed(0)}" cy="${blobY.toFixed(0)}" r="${(90 + r() * 40).toFixed(0)}" fill="${p.bg2}"/>` +
        dots(r, p.paper, 14, 400, 240) + MOTIFS[i.motif](p, r, i) + seasonDecor(i.season, p, r);
      if (i.advanced) body += rocket(372, 196, p);
      if (i.year) body += chip(400 - 26 - i.year.length * 8.6, 200, i.year, p.ink, p.paper);
      return uri(doc(400, 240, body));
    });
  }

  // ------------------------------------------------------------------ иллюстрации направлений (400×240)
  const DIRS = {
    code(p) {
      return `<rect x="96" y="44" width="208" height="132" rx="12" fill="${p.ink}"/><rect x="106" y="54" width="188" height="112" rx="6" fill="${p.paper}"/>` +
        codeLines(p, rng(11), 118, 66, 160, 5, false) + `<rect x="236" y="134" width="3" height="16" fill="${p.main}"/>` +
        `<path d="M70 176H330l-16 18H86z" fill="${p.bg2}" stroke="${p.ink}" stroke-width="3" stroke-linejoin="round"/>` +
        `<text x="58" y="104" ${FONT} font-size="46" font-weight="800" fill="${p.main}">{</text><text x="318" y="104" ${FONT} font-size="46" font-weight="800" fill="${p.acc}">}</text>`;
    },
    lang(p) {
      let mer = "";
      for (const rx of [18, 36]) mer += `<ellipse cx="140" cy="128" rx="${rx}" ry="56" fill="none" stroke="${p.paper}" stroke-width="2.5" opacity=".75"/>`;
      return `<circle cx="140" cy="128" r="56" fill="${p.main}"/>` + mer +
        `<path d="M84 128H196M92 100H188M92 156H188" stroke="${p.paper}" stroke-width="2.5" opacity=".75"/>` +
        `<path d="M222 52h112a14 14 0 0 1 14 14v34a14 14 0 0 1-14 14h-80l-20 16v-16h-12a14 14 0 0 1-14-14V66a14 14 0 0 1 14-14z" fill="${p.paper}"/>` +
        `<text x="278" y="91" text-anchor="middle" ${FONT} font-size="22" font-weight="800" fill="${p.ink}">Hi there!</text>` +
        `<path d="M238 138h86a14 14 0 0 1 14 14v26a14 14 0 0 1-14 14h-14v14l-16-14h-56a14 14 0 0 1-14-14v-26a14 14 0 0 1 14-14z" fill="${p.acc}"/>` +
        `<text x="281" y="171" text-anchor="middle" ${FONT} font-size="18" font-weight="800" fill="${p.ink}">How are you?</text>`;
    },
    math(p) {
      let ticks = "";
      for (let i = 0; i <= 12; i++) { const a = Math.PI - (i / 12) * Math.PI; ticks += `<path d="M${(150 + Math.cos(a) * 70).toFixed(1)} ${(170 - Math.sin(a) * 70).toFixed(1)}L${(150 + Math.cos(a) * (i % 3 ? 62 : 56)).toFixed(1)} ${(170 - Math.sin(a) * (i % 3 ? 62 : 56)).toFixed(1)}" stroke="${p.ink}" stroke-width="2"/>`; }
      let ruler = "";
      for (let i = 0; i < 12; i++) ruler += `<path d="M${226 + i * 12} 196v${i % 2 ? -8 : -14}" stroke="${p.ink}" stroke-width="2"/>`;
      return `<path d="M70 170a80 80 0 0 1 160 0z" fill="${p.acc}"/><path d="M110 170a40 40 0 0 1 80 0z" fill="${p.bg}"/>` + ticks +
        `<rect x="218" y="170" width="152" height="30" rx="5" fill="${p.paper}" stroke="${p.ink}" stroke-width="2.5"/>` + ruler +
        `<g transform="rotate(14 300 60)"><path d="M300 44L276 150M300 44L326 150" stroke="${p.main}" stroke-width="6" stroke-linecap="round"/><circle cx="300" cy="44" r="9" fill="${p.ink}"/></g>` +
        `<text x="76" y="78" ${FONT} font-size="44" font-weight="800" font-style="italic" fill="${p.main}">π</text>`;
    },
    robot(p) {
      let traces = "";
      [[40, 60, 120, 60, 120, 100], [40, 200, 100, 200, 100, 150], [360, 40, 300, 40, 300, 80], [370, 210, 290, 210, 290, 170]].forEach(([a, b, c2, d, e, f]) => {
        traces += `<path d="M${a} ${b}H${c2}V${f}" stroke="${p.main}" stroke-width="4" fill="none" stroke-linecap="round"/><circle cx="${a}" cy="${b}" r="6" fill="${p.acc}"/>`;
      });
      return traces + `<rect x="120" y="80" width="170" height="100" rx="10" fill="${p.ink}"/>` +
        [0, 1, 2, 3, 4, 5].map((i) => `<rect x="${132 + i * 26}" y="70" width="10" height="12" fill="${p.ink}"/><rect x="${132 + i * 26}" y="178" width="10" height="12" fill="${p.ink}"/>`).join("") +
        gear(205, 130, 34, 10, p.acc, p.ink) + `<circle cx="205" cy="130" r="5" fill="${p.acc}"/>`;
    },
    book(p) { return MOTIFS.book(p, rng(5)); },
  };
  const DIR_PAL = { code: 0, lang: 4, math: 3, robot: 7, book: 2 };
  function direction(name) {
    const i = info({ title: "", discipline: name });
    const kind = i.motif === "python" || i.motif === "web" ? "code" : DIRS[i.motif] ? i.motif : "book";
    return memo("d" + name, () => {
      const p = PAL[DIR_PAL[kind] ?? hash(name) % PAL.length];
      const r = rng(hash(name));
      return uri(doc(400, 240, `<rect width="400" height="240" fill="${p.bg}"/><circle cx="${(60 + r() * 280).toFixed(0)}" cy="${(40 + r() * 160).toFixed(0)}" r="110" fill="${p.bg2}"/>` +
        dots(r, p.paper, 12, 400, 240) + DIRS[kind](p)));
    });
  }

  // ------------------------------------------------------------------ сцены лендинга
  function hero() {
    return memo("hero", () => {
      const p = PAL[0];
      const body =
        `<path d="M70 120C90 40 230 10 330 40S520 90 520 200 440 400 300 400 60 360 50 260 50 160 70 120z" fill="${p.bg}"/>` +
        `<circle cx="452" cy="86" r="46" fill="#ffe7a6"/>` +
        // ноутбук с видеоуроком
        `<rect x="150" y="128" width="270" height="178" rx="14" fill="${p.ink}"/><rect x="162" y="140" width="246" height="154" rx="6" fill="#ffffff"/>` +
        `<rect x="162" y="140" width="246" height="22" fill="#eef1fb"/><circle cx="176" cy="151" r="4" fill="#e8573a"/><circle cx="189" cy="151" r="4" fill="#ffc23c"/><circle cx="202" cy="151" r="4" fill="#17936b"/>` +
        `<rect x="174" y="172" width="140" height="98" rx="8" fill="${p.bg2}"/>` +
        `<circle cx="244" cy="206" r="18" fill="#f2b48a"/><path d="M222 200a22 24 0 0 1 44 0c-6-10-38-10-44 0z" fill="#3a2a22"/>` +
        `<path d="M208 270c4-30 68-30 72 0z" fill="${p.main}"/>` +
        `<rect x="324" y="172" width="72" height="10" rx="5" fill="${p.main}"/><rect x="324" y="190" width="56" height="8" rx="4" fill="#d6dcf0"/>` +
        `<rect x="324" y="206" width="64" height="8" rx="4" fill="#d6dcf0"/><rect x="324" y="222" width="44" height="8" rx="4" fill="#d6dcf0"/>` +
        `<rect x="324" y="244" width="72" height="26" rx="8" fill="#ffc23c"/><text x="360" y="262" text-anchor="middle" ${FONT} font-size="12" font-weight="700" fill="${p.ink}">Сдать ДЗ</text>` +
        `<rect x="174" y="278" width="222" height="6" rx="3" fill="#e3e7f5"/><rect x="174" y="278" width="128" height="6" rx="3" fill="${p.main}"/>` +
        `<path d="M118 306H452l-20 26H138z" fill="#c7d0f2"/><rect x="250" y="310" width="70" height="6" rx="3" fill="#aab6e6"/>` +
        // стол
        `<rect x="40" y="332" width="500" height="14" rx="7" fill="${p.ink}"/><rect x="70" y="346" width="12" height="70" fill="${p.ink}"/><rect x="498" y="346" width="12" height="70" fill="${p.ink}"/>` +
        // растение
        `<path d="M62 272h52l-8 60H70z" fill="#e8573a"/>` + leaf(88, 268, -100, GREEN, 1.6) + leaf(86, 270, -140, "#2f8a4a", 1.4) + leaf(90, 270, -50, "#2f8a4a", 1.4) + leaf(88, 240, -95, GREEN, 1.1) +
        // тетрадь
        `<g transform="rotate(-8 480 300)"><rect x="440" y="250" width="86" height="80" rx="6" fill="#ffffff" stroke="${p.ink}" stroke-width="2.5"/>` +
        [0, 1, 2].map((i) => `<path d="M452 ${272 + i * 18}l5 5 9-10" stroke="#17936b" stroke-width="3" fill="none" stroke-linecap="round" stroke-linejoin="round"/><rect x="474" y="${270 + i * 18}" width="${40 - i * 8}" height="6" rx="3" fill="#d6dcf0"/>`).join("") + `</g>` +
        // кружка
        `<rect x="404" y="300" width="30" height="32" rx="6" fill="${p.main}"/><path d="M434 308a8 8 0 0 1 0 16" stroke="${p.main}" stroke-width="5" fill="none"/>` +
        `<path d="M412 292q4-8 0-14M424 292q4-8 0-14" stroke="#9aa6cc" stroke-width="3" fill="none" stroke-linecap="round"/>` +
        // карточка «проверено»
        `<g transform="translate(-44 -30)"><rect x="86" y="96" width="150" height="56" rx="14" fill="${p.ink}" opacity=".1" transform="translate(5 6)"/><rect x="86" y="96" width="150" height="56" rx="14" fill="#ffffff"/>` +
        `<circle cx="112" cy="124" r="14" fill="#17936b"/><path d="M105 124l5 5 9-10" stroke="#fff" stroke-width="3" fill="none" stroke-linecap="round" stroke-linejoin="round"/>` +
        `<text x="134" y="120" ${FONT} font-size="13" font-weight="700" fill="${p.ink}">Проверено</text><text x="134" y="138" ${FONT} font-size="12" fill="#5d6378">92 из 100</text></g>`;
      return uri(doc(560, 430, body));
    });
  }
  function audience(kind) {
    return memo("a" + kind, () => {
      const p = PAL[{ kids: 3, teens: 5, adults: 2 }[kind] || 0];
      let body = `<rect width="200" height="140" rx="20" fill="${p.bg}"/><circle cx="150" cy="40" r="44" fill="${p.bg2}"/>`;
      if (kind === "kids") body +=
        `<path d="M74 52a26 26 0 0 1 52 0" fill="none" stroke="${p.ink}" stroke-width="6"/><rect x="62" y="48" width="76" height="72" rx="18" fill="${p.main}"/>` +
        `<rect x="76" y="82" width="48" height="28" rx="8" fill="${p.acc}"/><rect x="92" y="78" width="16" height="8" rx="4" fill="${p.ink}"/>` +
        `<g transform="rotate(35 160 96)"><rect x="152" y="56" width="14" height="64" rx="3" fill="#ffc23c"/><path d="M152 120l7 14 7-14z" fill="#f2c89c"/><rect x="152" y="56" width="14" height="10" fill="#e8573a"/></g>`;
      else if (kind === "teens") body +=
        `<rect x="54" y="62" width="92" height="58" rx="8" fill="${p.ink}"/><rect x="60" y="68" width="80" height="44" rx="4" fill="${p.paper}"/>` +
        codeLines(p, rng(3), 68, 76, 64, 2, false) + `<path d="M44 120H156l-8 8H52z" fill="${p.bg2}" stroke="${p.ink}" stroke-width="2"/>` +
        `<path d="M64 56a36 36 0 0 1 72 0" fill="none" stroke="${p.main}" stroke-width="7" stroke-linecap="round"/><rect x="54" y="48" width="18" height="28" rx="8" fill="${p.main}"/><rect x="128" y="48" width="18" height="28" rx="8" fill="${p.main}"/>`;
      else body +=
        `<rect x="40" y="38" width="80" height="84" rx="10" fill="${p.paper}" stroke="${p.ink}" stroke-width="2.5"/><rect x="40" y="38" width="80" height="20" rx="10" fill="${p.main}"/>` +
        [0, 1, 2].map((row) => [0, 1, 2, 3].map((col) => `<rect x="${50 + col * 17}" y="${66 + row * 17}" width="11" height="11" rx="3" fill="${row === 1 && col === 2 ? p.acc : p.bg2}"/>`).join("")).join("") +
        `<rect x="128" y="74" width="40" height="46" rx="8" fill="${p.acc}"/><path d="M168 84a10 10 0 0 1 0 22" stroke="${p.acc}" stroke-width="6" fill="none"/>` +
        `<path d="M140 66q5-8 0-16M154 66q5-8 0-16" stroke="${p.ink}" stroke-width="3" fill="none" stroke-linecap="round" opacity=".5"/>`;
      return uri(doc(200, 140, body));
    });
  }

  return { course, direction, hero, audience };
})();
