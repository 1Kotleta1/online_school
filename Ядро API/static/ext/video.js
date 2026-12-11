/* «Вектор·Видео» — учебный видеохостинг. Плеер воспроизводит урок (демонстрационная визуализация вместо
   медиафайла), показывает главы и отправляет прогресс просмотра в ядро: от 90 % урок засчитывается просмотренным. */
"use strict";

const PLAY = "M8 5v14l11-7z", PAUSE = "M7 5h3v14H7zM14 5h3v14h-3z", BACK = "M11 17l-5-5 5-5M18 17l-5-5 5-5", FWD = "M13 17l5-5-5-5M6 17l5-5-5-5",
  FULL = "M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5", CLOSE = "M6 6l12 12M18 6 6 18";
const lessonId = Number(location.pathname.split("/").pop());
const fmtT = (s) => { s = Math.max(0, Math.floor(s)); const m = Math.floor(s / 60); return `${String(m).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`; };

async function main() {
  if (!extToken()) return fail("Плеер открывается из личного кабинета: войдите в кабинет «Вектор» и нажмите «Смотреть урок».", h("a", { class: "btn primary", href: "/#/login" }, "Войти"));
  let v;
  try { v = await extApi("GET", "/video/" + lessonId); } catch (e) { return fail(e.message, h("a", { class: "btn", href: "/" }, "В кабинет")); }
  const duration = (v.duration_min || 45) * 60;
  const chapters = v.chapters && v.chapters.length ? v.chapters : ["Урок"];
  const canSave = !!v.progress_pct || v.progress_pct === 0 || v.progress_pct === null;
  let t = Math.min(duration * (Number(v.progress_pct) || 0) / 100, duration - 1);
  if (Number(v.progress_pct) >= 99) t = 0;
  let playing = false, speed = 1, last = 0, sentPct = Number(v.progress_pct) || 0, raf = 0;
  const embedded = window.self !== window.top;

  const canvas = h("canvas", { "aria-hidden": "true" });
  const chapterEl = h("div", { class: "chapter" });
  const headEl = h("h1", {}, v.title);
  const textEl = h("p", {}, `${v.course_title} · ${v.module_title || ""} · ${v.teacher || ""}`);
  const slide = h("div", { class: "slide" }, chapterEl, headEl, textEl);
  const bigPlay = h("button", { class: "big-play", type: "button", "aria-label": "Воспроизвести" }, svgIcon(PLAY, true));
  const stage = h("div", { class: "stage", role: "button", tabindex: "0", "aria-label": "Видео урока: воспроизведение и пауза" }, canvas, slide, bigPlay);
  const fill = h("div", { class: "fill" });
  const timeline = h("div", { class: "timeline", role: "slider", tabindex: "0", "aria-label": "Позиция", "aria-valuemin": 0, "aria-valuemax": duration }, fill,
    chapters.slice(1).map((_, i) => h("span", { class: "tick", style: { left: ((i + 1) / chapters.length * 100) + "%" } })));
  const timeEl = h("span", { class: "time" });
  const savedEl = h("span", { class: "saved" }, sentPct >= 90 ? "Урок просмотрен ✓" : sentPct ? `Сохранено: ${Math.round(sentPct)} %` : "");
  const playBtn = h("button", { class: "icon-btn", type: "button", "aria-label": "Воспроизвести / пауза" }, svgIcon(PLAY, true));
  const chapBox = h("div", { class: "chapters" }, chapters.map((c, i) => h("button", { type: "button", onclick: () => seek(i / chapters.length * duration) }, `${i + 1}. ${c}`)));
  const speedSel = h("select", { "aria-label": "Скорость", onchange: (e) => { speed = Number(e.target.value); } },
    [["1", "1×"], ["1.5", "1.5×"], ["2", "2×"], ["30", "30× (демо)"], ["120", "120× (демо)"]].map(([val, txt]) => h("option", { value: val }, txt)));

  const top = h("div", { class: "player-top" }, h("div", { class: "row" }, brand("Вектор·Видео", "учебный видеохостинг"), h("span", { class: "t" }, v.title)),
    h("div", { class: "row" }, savedEl,
      embedded ? null : h("a", { class: "btn small ghost", href: "/#/home" }, "В кабинет"),
      h("button", { class: "icon-btn", type: "button", "aria-label": "Во весь экран", onclick: () => (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen?.()) }, svgIcon(FULL))));
  const controls = h("div", { class: "controls" }, timeline,
    h("div", { class: "ctl-row" }, playBtn,
      h("button", { class: "icon-btn", type: "button", "aria-label": "Назад 10 секунд", onclick: () => seek(t - 10 * Math.max(1, speed)) }, svgIcon(BACK)),
      h("button", { class: "icon-btn", type: "button", "aria-label": "Вперёд 10 секунд", onclick: () => seek(t + 10 * Math.max(1, speed)) }, svgIcon(FWD)),
      timeEl, h("span", { class: "grow" }), h("label", { class: "row small" }, "Скорость", speedSel)),
    chapBox);
  document.getElementById("app").replaceChildren(h("div", { class: "player" }, top, stage, controls));

  // визуализация: волны и частицы
  const ctx = canvas.getContext("2d");
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  function draw(time) {
    const w = canvas.width = canvas.clientWidth * devicePixelRatio, hh = canvas.height = canvas.clientHeight * devicePixelRatio;
    ctx.clearRect(0, 0, w, hh);
    const phase = reduced ? 0 : time / 1000;
    for (let k = 0; k < 3; k++) {
      ctx.beginPath();
      const amp = hh * (playing ? .06 : .03) * (1 + k * .4);
      for (let x = 0; x <= w; x += 8 * devicePixelRatio) {
        const y = hh * .78 + Math.sin(x / (120 + k * 40) / devicePixelRatio + phase * (1 + k * .3)) * amp;
        x === 0 ? ctx.moveTo(x, y) : ctx.lineTo(x, y);
      }
      ctx.strokeStyle = ["rgba(34,211,238,.55)", "rgba(59,130,246,.4)", "rgba(139,92,246,.35)"][k];
      ctx.lineWidth = 2 * devicePixelRatio;
      ctx.stroke();
    }
  }
  function chapterAt(sec) { return Math.min(chapters.length - 1, Math.floor(sec / duration * chapters.length)); }
  let shownChapter = -1;
  function paint() {
    const pct = t / duration * 100;
    fill.style.width = pct + "%";
    timeline.setAttribute("aria-valuenow", Math.round(t));
    timeEl.textContent = `${fmtT(t)} / ${fmtT(duration)}`;
    const c = chapterAt(t);
    if (c !== shownChapter) {
      shownChapter = c;
      slide.classList.add("swap");
      setTimeout(() => { chapterEl.textContent = `Глава ${c + 1} из ${chapters.length} · ${chapters[c]}`; slide.classList.remove("swap"); }, 200);
      chapBox.querySelectorAll("button").forEach((b, i) => b.classList.toggle("on", i === c));
    }
  }
  async function save(force) {
    if (!canSave) return;
    const pct = Math.min(100, Math.round(t / duration * 100));
    if (!force && pct < sentPct + 10 && !(pct >= 90 && sentPct < 90)) return;
    if (pct <= sentPct && !force) return;
    const prev = sentPct;
    sentPct = Math.max(sentPct, pct);
    try {
      await extApi("POST", `/student/lessons/${lessonId}/progress`, { progress: sentPct });
      savedEl.textContent = sentPct >= 90 ? "Урок просмотрен ✓" : `Сохранено: ${sentPct} %`;
      if (sentPct >= 90 && prev < 90) savedEl.classList.add("grad");
    } catch (e) {
      if (e.status === 403) { savedEl.textContent = "Просмотр без отметки (не ученик курса)"; sentPct = 101; }
      else { sentPct = prev; savedEl.textContent = "Прогресс не сохранён: " + e.message; }
    }
  }
  // время воспроизведения считает таймер (работает и в фоне), отрисовка — requestAnimationFrame
  setInterval(() => {
    const now = performance.now();
    const dt = last ? Math.min(1, (now - last) / 1000) : 0;
    last = now;
    if (!playing) return;
    t = Math.min(duration, t + dt * speed);
    if (t >= duration) { setPlaying(false); save(true); } else save(false);
    paint();
  }, 200);
  function loop(time) { paint(); draw(time); raf = requestAnimationFrame(loop); }
  function setPlaying(p) {
    playing = p;
    stage.classList.toggle("playing", p);
    playBtn.replaceChildren(svgIcon(p ? PAUSE : PLAY, true));
    if (!p) save(true);
  }
  function seek(sec) { t = Math.max(0, Math.min(duration - 0.5, sec)); paint(); }
  stage.addEventListener("click", () => setPlaying(!playing));
  bigPlay.addEventListener("click", (e) => { e.stopPropagation(); setPlaying(true); });
  playBtn.addEventListener("click", () => setPlaying(!playing));
  timeline.addEventListener("click", (e) => { const r = timeline.getBoundingClientRect(); seek((e.clientX - r.left) / r.width * duration); });
  document.addEventListener("keydown", (e) => {
    if (e.target instanceof HTMLSelectElement) return;
    if (e.key === " " || e.key === "k") { e.preventDefault(); setPlaying(!playing); }
    if (e.key === "ArrowRight") seek(t + 10 * Math.max(1, speed));
    if (e.key === "ArrowLeft") seek(t - 10 * Math.max(1, speed));
  });
  window.addEventListener("pagehide", () => { if (playing) save(true); });
  document.addEventListener("visibilitychange", () => { if (document.hidden && playing) setPlaying(false); });
  raf = requestAnimationFrame(loop);
}
document.addEventListener("DOMContentLoaded", main);
