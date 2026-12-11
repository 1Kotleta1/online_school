/* Онлайн-школа — графики подсистемы статистики (неделя 8).
   Чистый SVG без внешних библиотек (политика CSP: script-src 'self').
   Цвета — только через CSS-классы и переменные (светлая и тёмная тема в app.css).
   Каждый график: легенда (≥ 2 рядов), всплывающая подсказка при наведении,
   переключатель «Таблица» с теми же данными, подпись для экранного диктора.
   Текст из API выводится только через textContent. */
"use strict";

const Charts = (() => {
  const NS = "http://www.w3.org/2000/svg";
  const MONTHS = ["янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"];
  const MONTHS_FULL = ["январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь",
    "октябрь", "ноябрь", "декабрь"];

  // ---------------------------------------------------------------- помощники
  function s(tag, attrs, ...children) {
    const el = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined) el.setAttribute(k, v);
    for (const c of children.flat()) if (c) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
    return el;
  }
  function d(tag, cls, ...children) {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    for (const c of children.flat()) if (c !== null && c !== undefined && c !== false) el.append(c instanceof Node ? c : document.createTextNode(String(c)));
    return el;
  }
  const num = (v, digits = 1) => v === null || v === undefined ? "—" : Number(v).toLocaleString("ru-RU", { maximumFractionDigits: digits });
  const money = (v) => v === null || v === undefined ? "—" : Number(v).toLocaleString("ru-RU", { maximumFractionDigits: 0 }) + " ₽";
  function compact(v) {
    const a = Math.abs(v);
    if (a >= 1e6) return num(v / 1e6, 1) + " млн";
    if (a >= 1e4) return num(v / 1e3, 0) + " тыс.";
    return num(v, 1);
  }
  function monthLabel(iso, withYear) {
    const [y, m] = iso.split("-").map(Number);
    return MONTHS[m - 1] + (withYear ? " " + String(y).slice(2) : "");
  }
  function monthTitle(iso) {
    const [y, m] = iso.split("-").map(Number);
    return MONTHS_FULL[m - 1] + " " + y;
  }
  function niceStep(v) {
    if (v <= 0) return 1;
    const e = Math.pow(10, Math.floor(Math.log10(v)));
    const f = v / e;
    return (f < 1.5 ? 1 : f < 3 ? 2 : f < 7 ? 5 : 10) * e;
  }
  function scale(max, ticks = 4) {
    const step = niceStep((max || 1) / ticks);
    const top = Math.max(step, Math.ceil((max || 1) / step) * step);
    const out = [];
    for (let t = 0; t <= top + step / 2; t += step) out.push(t);
    return { top, ticks: out };
  }
  // столбик со скруглённым концом 4px (у основания — прямой)
  function vbar(x, y, w, h, r = 4) {
    r = Math.min(r, w / 2, h);
    return `M${x},${y + h}V${y + r}Q${x},${y} ${x + r},${y}H${x + w - r}Q${x + w},${y} ${x + w},${y + r}V${y + h}Z`;
  }
  function hbar(x, y, w, h, r = 4) {
    r = Math.min(r, h / 2, w);
    return `M${x},${y}H${x + w - r}Q${x + w},${y} ${x + w},${y + r}V${y + h - r}Q${x + w},${y + h} ${x + w - r},${y + h}H${x}Z`;
  }

  // ---------------------------------------------------------------- подсказка
  let tip = null;
  function showTip(evt, title, rows) {
    if (!tip) { tip = d("div", "chart-tip"); tip.setAttribute("role", "tooltip"); document.body.append(tip); }
    tip.replaceChildren(d("div", "tt", title),
      ...rows.map((r) => d("div", "tr", d("span", "sw " + (r.cls || "")), d("span", "tn", r.name), d("b", null, r.value))));
    tip.hidden = false;
    const pad = 14, w = tip.offsetWidth, hgt = tip.offsetHeight;
    let x = evt.clientX + pad, y = evt.clientY + pad;
    if (x + w > window.innerWidth - 8) x = evt.clientX - w - pad;
    if (y + hgt > window.innerHeight - 8) y = evt.clientY - hgt - pad;
    tip.style.left = Math.max(8, x) + "px";
    tip.style.top = Math.max(8, y) + "px";
  }
  function hideTip() { if (tip) tip.hidden = true; }

  // ---------------------------------------------------------------- адаптивная отрисовка
  function responsive(draw, height) {
    const box = d("div", "chart-box");
    box.style.height = height + "px";
    let lastW = 0;
    const ro = new ResizeObserver(() => {
      const w = Math.floor(box.clientWidth);
      if (!w || w === lastW) return;
      lastW = w;
      box.replaceChildren(draw(w, height));
    });
    ro.observe(box);
    return box;
  }

  function legend(series) {
    if (series.length < 2) return null;
    return d("div", "legend", series.map((r) => d("span", "li", d("span", "sw " + r.cls), r.name)));
  }

  // оси и сетка для графиков по месяцам/категориям
  function frame(svg, w, h, labels, max, fmtAxis, m) {
    const sc = scale(max);
    const plotW = w - m.l - m.r, plotH = h - m.t - m.b;
    const y = (v) => m.t + plotH - (v / sc.top) * plotH;
    for (const t of sc.ticks) {
      svg.append(s("line", { class: t === 0 ? "axis" : "gl", x1: m.l, x2: w - m.r, y1: y(t), y2: y(t) }));
      svg.append(s("text", { class: "tick", x: m.l - 6, y: y(t) + 4, "text-anchor": "end" }, fmtAxis(t)));
    }
    const band = plotW / labels.length;
    const every = Math.ceil(labels.length / Math.max(1, Math.floor(plotW / 46)));
    labels.forEach((lb, i) => {
      if (i % every) return;
      svg.append(s("text", { class: "tick", x: m.l + band * (i + 0.5), y: h - 6, "text-anchor": "middle" }, lb));
    });
    return { y, band, plotH, sc };
  }

  // ---------------------------------------------------------------- столбцы (группы или стопки)
  /* opts: {labels, titles, series:[{name, cls, values}], stacked, fmt, axis, height, aria} */
  function columns(opts) {
    const height = opts.height || 240;
    const fmt = opts.fmt || num, axis = opts.axis || compact;
    const draw = (w, h) => {
      const svg = s("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, role: "img", "aria-label": opts.aria || "" });
      const m = { l: 56, r: 8, t: 10, b: 24 };
      const n = opts.labels.length, k = opts.series.length;
      const totals = opts.labels.map((_, i) => opts.stacked
        ? opts.series.reduce((a, r) => a + (Number(r.values[i]) || 0), 0)
        : Math.max(...opts.series.map((r) => Number(r.values[i]) || 0)));
      const f = frame(svg, w, h, opts.labels, Math.max(...totals, 0), axis, m);
      const gap = 2;
      const groupW = Math.min(f.band * 0.72, opts.stacked ? 24 : k * 24 + (k - 1) * gap);
      const barW = opts.stacked ? groupW : (groupW - (k - 1) * gap) / k;
      opts.labels.forEach((lb, i) => {
        const x0 = m.l + f.band * i + (f.band - groupW) / 2;
        const g = s("g", { class: "band" });
        let acc = 0;
        const segs = opts.series.map((r, j) => ({ r, j, v: Number(r.values[i]) || 0 })).filter((q) => q.v > 0);
        segs.forEach((q, idx) => {
          if (opts.stacked) {
            const yTop = f.y(acc + q.v), yBot = f.y(acc);
            const top = idx === segs.length - 1;
            const hh = Math.max(0, yBot - yTop - (idx > 0 ? gap : 0));
            g.append(s("path", { class: "mark " + q.r.cls, d: top ? vbar(x0, yTop, barW, hh) : `M${x0},${yTop}h${barW}v${hh}h${-barW}Z` }));
            acc += q.v;
          } else {
            const x = x0 + q.j * (barW + gap), yTop = f.y(q.v);
            g.append(s("path", { class: "mark " + q.r.cls, d: vbar(x, yTop, barW, f.y(0) - yTop) }));
          }
        });
        const hit = s("rect", { class: "hit", x: m.l + f.band * i, y: m.t, width: f.band, height: f.plotH });
        const rows = opts.series.map((r) => ({ cls: r.cls, name: r.name, value: fmt(r.values[i]) }));
        if (opts.stacked && opts.totalLabel) rows.push({ name: opts.totalLabel, value: fmt(totals[i]) });
        hit.addEventListener("mousemove", (e) => { g.classList.add("on"); showTip(e, (opts.titles || opts.labels)[i], rows); });
        hit.addEventListener("mouseleave", () => { g.classList.remove("on"); hideTip(); });
        svg.append(g, hit);
      });
      return svg;
    };
    return d("div", "chart", legend(opts.series), responsive(draw, height));
  }

  // ---------------------------------------------------------------- линии
  /* opts: {labels, titles, series:[{name, cls, values}], fmt, axis, max, ref:{value, label}, height, aria} */
  function line(opts) {
    const height = opts.height || 240;
    const fmt = opts.fmt || num, axis = opts.axis || compact;
    const draw = (w, h) => {
      const svg = s("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, role: "img", "aria-label": opts.aria || "" });
      const m = { l: 44, r: 12, t: 12, b: 24 };
      const all = opts.series.flatMap((r) => r.values).filter((v) => v !== null && v !== undefined).map(Number);
      const f = frame(svg, w, h, opts.labels, opts.max || Math.max(...all, opts.ref ? opts.ref.value : 0, 0), axis, m);
      const x = (i) => m.l + f.band * (i + 0.5);
      if (opts.ref) {
        svg.append(s("line", { class: "ref", x1: m.l, x2: w - m.r, y1: f.y(opts.ref.value), y2: f.y(opts.ref.value) }));
      }
      const cross = s("line", { class: "cross", x1: 0, x2: 0, y1: m.t, y2: m.t + f.plotH, visibility: "hidden" });
      svg.append(cross);
      for (const r of opts.series) {
        let dd = "", pen = false;
        r.values.forEach((v, i) => {
          if (v === null || v === undefined) { pen = false; return; }
          dd += (pen ? "L" : "M") + x(i) + "," + f.y(Number(v));
          pen = true;
        });
        svg.append(s("path", { class: "line " + r.cls, d: dd }));
        const showDots = opts.labels.length <= 24;
        r.values.forEach((v, i) => {
          if (v === null || v === undefined) return;
          if (showDots || i === r.values.length - 1) svg.append(s("circle", { class: "dot " + r.cls, cx: x(i), cy: f.y(Number(v)), r: 4 }));
        });
      }
      opts.labels.forEach((lb, i) => {
        const hit = s("rect", { class: "hit", x: m.l + f.band * i, y: m.t, width: f.band, height: f.plotH });
        const rows = opts.series.map((r) => ({ cls: r.cls, name: r.name, value: fmt(r.values[i]) }));
        hit.addEventListener("mousemove", (e) => {
          cross.setAttribute("x1", x(i)); cross.setAttribute("x2", x(i)); cross.setAttribute("visibility", "visible");
          showTip(e, (opts.titles || opts.labels)[i], rows);
        });
        hit.addEventListener("mouseleave", () => { cross.setAttribute("visibility", "hidden"); hideTip(); });
        svg.append(hit);
      });
      return svg;
    };
    const leg = opts.ref
      ? d("div", "legend", opts.series.map((r) => d("span", "li", d("span", "sw " + r.cls), r.name)),
          d("span", "li", d("span", "sw-ref"), opts.ref.label))
      : legend(opts.series);
    return d("div", "chart", leg, responsive(draw, height));
  }

  // ---------------------------------------------------------------- горизонтальные полосы
  /* opts: {items:[{label, value, note, cls}], fmt, max, cls, aria} — подписи слева, значение у конца полосы */
  function bars(opts) {
    const rowH = 34;
    const height = opts.items.length * rowH + 6;
    const fmt = opts.fmt || num;
    const draw = (w, h) => {
      const svg = s("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, role: "img", "aria-label": opts.aria || "" });
      const labelW = Math.min(opts.labelWidth || 190, Math.floor(w * 0.42));
      const valueW = 92;
      const plotW = Math.max(40, w - labelW - valueW);
      const max = opts.max || Math.max(...opts.items.map((i) => Number(i.value) || 0), 1);
      svg.append(s("line", { class: "axis", x1: labelW, x2: labelW, y1: 2, y2: h - 4 }));
      opts.items.forEach((it, i) => {
        const y = 4 + i * rowH, bh = 20;
        const bw = Math.max(0, (Number(it.value) || 0) / max * plotW);
        const g = s("g", { class: "band" });
        g.append(s("text", { class: "lbl", x: labelW - 8, y: y + bh / 2 + 4, "text-anchor": "end" }, it.label));
        if (bw > 0) g.append(s("path", { class: "mark " + (it.cls || opts.cls || "c1"), d: hbar(labelW, y, bw, bh) }));
        g.append(s("text", { class: "val", x: labelW + bw + 6, y: y + bh / 2 + 4 }, fmt(it.value) + (it.note ? " · " + it.note : "")));
        const hit = s("rect", { class: "hit", x: 0, y: y - 6, width: w, height: rowH });
        hit.addEventListener("mousemove", (e) => { g.classList.add("on"); showTip(e, it.label, [{ cls: it.cls || opts.cls || "c1", name: opts.name || "Значение", value: fmt(it.value) + (it.note ? " (" + it.note + ")" : "") }]); });
        hit.addEventListener("mouseleave", () => { g.classList.remove("on"); hideTip(); });
        svg.append(g, hit);
      });
      return svg;
    };
    return d("div", "chart", responsive(draw, height));
  }

  // ---------------------------------------------------------------- сегментированная полоса (одно целое из частей)
  /* opts: {parts:[{label, value, cls}], fmt} */
  function segmented(opts) {
    const total = opts.parts.reduce((a, p) => a + (Number(p.value) || 0), 0);
    const fmt = opts.fmt || num;
    const bar = d("div", "seg");
    bar.setAttribute("role", "img");
    bar.setAttribute("aria-label", opts.parts.map((p) => `${p.label}: ${fmt(p.value)}`).join("; "));
    for (const p of opts.parts) {
      const v = Number(p.value) || 0;
      if (!v) continue;
      const share = total ? v / total : 0;
      const part = d("div", "seg-part " + p.cls, share >= 0.12 ? Math.round(share * 100) + " %" : "");
      part.style.flexGrow = String(v);
      part.addEventListener("mousemove", (e) => showTip(e, p.label, [{ cls: p.cls, name: "Учеников", value: fmt(v) + " (" + Math.round(share * 100) + " %)" }]));
      part.addEventListener("mouseleave", hideTip);
      bar.append(part);
    }
    const leg = d("div", "legend", opts.parts.map((p) => d("span", "li", d("span", "sw " + p.cls), `${p.label} — ${fmt(p.value)}`)));
    return d("div", "chart", total ? bar : d("div", "empty", "Нет данных"), leg);
  }

  // ---------------------------------------------------------------- шкала выполнения (meter)
  function meter(value, max, label) {
    const pct = max ? Math.max(0, Math.min(100, value / max * 100)) : 0;
    const fill = d("span", "meter-fill");
    fill.style.width = pct + "%";
    const el = d("span", "meter", fill);
    el.setAttribute("role", "meter");
    el.setAttribute("aria-valuemin", "0");
    el.setAttribute("aria-valuemax", String(max || 0));
    el.setAttribute("aria-valuenow", String(value || 0));
    if (label) el.setAttribute("aria-label", label);
    return el;
  }

  // ---------------------------------------------------------------- плитки показателей
  /* m: {title, value, prev_value, unit, metric}; badUp — рост показателя плохой (возвраты) */
  function tile(m, badUp) {
    const fmtV = (v) => m.unit === "₽" ? compactMoney(v) : m.unit === "%" ? num(v) + " %" : num(v);
    const el = d("div", "kpi", d("div", "kpi-l", m.title), d("div", "kpi-v", fmtV(m.value)));
    if (m.prev_value !== null && m.prev_value !== undefined && m.value !== null && m.value !== undefined) {
      const cur = Number(m.value), prev = Number(m.prev_value), diff = cur - prev;
      const dir = diff > 0 ? "up" : diff < 0 ? "down" : "flat";
      const good = dir === "flat" ? "" : ((dir === "up") !== Boolean(badUp) ? " good" : " bad");
      const arrow = dir === "up" ? "▲" : dir === "down" ? "▼" : "•";
      const rel = prev ? diff / Math.abs(prev) * 100 : null;
      let text, tail = " к прошлому периоду";
      if (m.unit === "%" || m.metric === "avg_score") {
        text = (diff > 0 ? "+" : "") + num(diff) + (m.unit === "%" ? " п. п." : "");
      } else if (rel === null || Math.abs(rel) > 300) {
        text = "было " + fmtV(prev); tail = " в прошлом периоде";   // база слишком мала для процентов
      } else {
        text = (rel > 0 ? "+" : "") + num(rel, 0) + " %";
      }
      el.append(d("div", "kpi-d" + good, arrow + " " + text, d("span", "muted", tail)));
    } else if ("prev_value" in m) {
      el.append(d("div", "kpi-d", d("span", "muted", "нет данных за прошлый период")));
    }
    return el;
  }
  function compactMoney(v) {
    if (v === null || v === undefined) return "—";
    const a = Math.abs(Number(v));
    if (a >= 1e6) return num(v / 1e6, 2) + " млн ₽";
    return money(v);
  }

  // ---------------------------------------------------------------- карточка с переключателем «Таблица»
  function panel(title, subtitle, chartEl, tableEl) {
    const body = d("div", "panel-body", chartEl);
    const head = d("div", "panel-head", d("div", null, d("h2", null, title), subtitle ? d("div", "muted small", subtitle) : null));
    if (tableEl) {
      const btn = d("button", "btn small ghost", "Таблица");
      btn.type = "button";
      btn.setAttribute("aria-pressed", "false");
      btn.addEventListener("click", () => {
        const on = btn.getAttribute("aria-pressed") !== "true";
        btn.setAttribute("aria-pressed", String(on));
        btn.textContent = on ? "График" : "Таблица";
        body.replaceChildren(on ? tableEl : chartEl);
      });
      head.append(btn);
    }
    return d("section", "card chart-card", head, body);
  }

  return { columns, line, bars, segmented, meter, tile, panel, monthLabel, monthTitle, compact, compactMoney, money, num };
})();
