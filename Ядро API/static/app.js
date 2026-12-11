/* «Вектор» — онлайн-школа. Веб-интерфейс (SPA) поверх REST API ядра.
   Без внешних библиотек и встроенных обработчиков (CSP: script-src 'self', style-src 'self').
   Весь текст из API выводится через textContent — защита от XSS.
   Файлы: app.js — ядро, публичная часть и общие разделы; roles.js — ученик и родитель;
   staff.js — преподаватель, методист, администратор БД; stats.js — статистика (неделя 8). */
"use strict";

const API = "/api/v1";
const ROLE_TITLES = { student: "Ученик", parent: "Родитель", teacher: "Преподаватель", methodist: "Методист", admin: "Администратор БД" };
const STATUS = {
  pending: ["не сдано", "warn"], submitted: ["отправлено", ""], reviewing: ["на проверке", "violet"], returned: ["на доработке", "warn"],
  graded: ["оценено", "ok"], late: ["просрочено", "crit"],
  planned: ["запланирован", ""], live: ["идёт", "warn"], completed: ["проведён", "ok"], cancelled: ["отменён", "muted"],
  active: ["обучается", "ok"], dropped: ["отчислен", "muted"], suspended: ["приостановлено", "warn"],
  paid: ["оплачено", "ok"], failed: ["ошибка", "crit"], refunded: ["возврат", "muted"],
  draft: ["черновик", "muted"], published: ["опубликован", "ok"], archived: ["в архиве", "muted"],
  issued: ["выдан", "ok"], revoked: ["отозван", "crit"], ok: ["работает", "ok"], degraded: ["частично", "warn"],
  unavailable: ["недоступен", "crit"], success: ["успешно", "ok"], approved: ["одобрена", "ok"], rejected: ["отклонена", "crit"],
};
const INVOICE_STATUS = { issued: ["к оплате", "warn"], paid: ["оплачен", "ok"], cancelled: ["отменён", "muted"], failed: ["ошибка", "crit"] };
const REQUEST_STATUS = { pending: ["ждёт решения родителя", "warn"], approved: ["одобрена · счёт выставлен", "neon"], rejected: ["отклонена", "crit"],
  paid: ["оплачена · зачислен", "ok"], cancelled: ["отменена", "muted"] };
const AGE_GROUPS = ["7-10", "11-14", "15-17", "18+"];
const AGE_TITLES = { "7-10": "7–10 лет", "11-14": "11–14 лет", "15-17": "15–17 лет", "18+": "18+" };
// обложки рисуются кодом (covers.js): у каждого курса своя, у направлений — свои иллюстрации
const courseImage = (c) => Covers.course(c);
const dirImage = (d) => Covers.direction(d);

// ------------------------------------------------------------------ состояние
const state = { token: null, role: null, user: null, roles: [], counters: Object.create(null) };
function store(k, v) { try { if (v === null) sessionStorage.removeItem(k); else sessionStorage.setItem(k, v); } catch (e) { /* недоступно */ } }
function load(k) { try { return sessionStorage.getItem(k); } catch (e) { return null; } }

// ------------------------------------------------------------------ иконки (SVG, без внешних файлов)
const ICONS = {
  logo: "M4 5l8 15 8-15M8.5 5h7", home: "M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z",
  grid: "M3 3h7v7H3zM14 3h7v7h-7zM14 14h7v7h-7zM3 14h7v7H3z", calendar: "M3 5h18v16H3zM3 10h18M8 3v4M16 3v4",
  play: "M8 5v14l11-7z", video: "M3 6h12v12H3zM15 10l6-4v12l-6-4", edit: "M4 20h4L19 9l-4-4L4 16zM13 7l4 4",
  star: "M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z", chart: "M4 20V10M10 20V4M16 20v-7M22 20H2",
  trend: "M3 17l6-6 4 4 8-8M15 7h6v6", book: "M4 4h6a3 3 0 0 1 3 3v13a2 2 0 0 0-2-2H4zM20 4h-6a3 3 0 0 0-3 3v13a2 2 0 0 1 2-2h7z",
  card: "M2 6h20v12H2zM2 10h20M6 15h4", gift: "M3 8h18v4H3zM5 12v9h14v-9M12 8v13M12 8c-2-4-6-4-6-1s6 1 6 1 6 2 6-1-4-3-6 1",
  chat: "M4 5h16v11H8l-4 4z", mail: "M3 5h18v14H3zM3 6l9 7 9-7", user: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0",
  users: "M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 3.5a4 4 0 0 1 0 7.5M22 21a7 7 0 0 0-4-6.3",
  check: "M4 12l5 5L20 6", review: "M2 12l5 5L18 6M12 17l1 1L22 8", send: "M22 2 11 13M22 2l-7 20-4-9-9-4z",
  award: "M12 15a6 6 0 1 0 0-12 6 6 0 0 0 0 12zM8.5 14 7 22l5-3 5 3-1.5-8", shield: "M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z",
  key: "M15 3a6 6 0 1 1-5.6 8.2L3 17.6V21h3.4l.6-.6V18h2.4v-2.4h2.4l1.2-1.2A6 6 0 0 1 15 3zM16.5 7.5h.01",
  db: "M4 6c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3zM4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3",
  archive: "M3 4h18v4H3zM5 8v12h14V8M10 12h4", activity: "M3 12h4l3-8 4 16 3-8h4", list: "M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01",
  layers: "M12 3l9 5-9 5-9-5zM3 13l9 5 9-5", target: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 12h.01",
  flame: "M12 2s5 5 5 10a5 5 0 0 1-10 0c0-2 1-3 1-3s0 3 2 3c0-4 2-6 2-10z", search: "M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM21 21l-4.3-4.3",
  logout: "M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4M10 17l-5-5 5-5M5 12h11", bell: "M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10 21h4",
  menu: "M4 6h16M4 12h16M4 18h16", x: "M6 6l12 12M18 6 6 18", chev: "M9 6l6 6-6 6", arrow: "M5 12h14M13 6l6 6-6 6",
  lock: "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4", clock: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2",
  file: "M14 3H6v18h12V7zM14 3v4h4", download: "M12 3v12M7 10l5 5 5-5M4 21h16",
  link: "M10 14a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1M14 10a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1", plus: "M12 5v14M5 12h14",
  trash: "M4 7h16M9 7V4h6v3M6 7l1 14h10l1-14", refresh: "M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7", zap: "M13 2 4 14h7l-1 8 9-12h-7z",
  globe: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18",
  info: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v6M12 7h.01", alert: "M12 3 2 20h20zM12 9v5M12 17h.01",
  eye: "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z", inbox: "M3 13h5l2 3h4l2-3h5M5 5h14l2 8v6H3v-6z",
  copy: "M9 9h11v11H9zM5 15H4V4h11v1", share: "M18 8a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM6 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM18 22a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM8.6 13.5l6.8 4M15.4 6.5l-6.8 4",
};
const ICON_ALIAS = { "📈": "trend", "📊": "chart", "📄": "file" };
function icon(name, cls) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("fill", name === "play" ? "currentColor" : "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", "1.8");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");
  if (cls) svg.setAttribute("class", cls);
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", ICONS[ICON_ALIAS[name] || name] || ICONS.grid);
  svg.append(path);
  return svg;
}

// ------------------------------------------------------------------ DOM-помощники
function h(tag, attrs, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === "class") el.className = v;
    else if (k === "style" && typeof v === "object") for (const [p, val] of Object.entries(v)) el.style.setProperty(p, val);
    else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (k === "value") el.value = v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const c of children.flat(Infinity)) {
    if (c === null || c === undefined || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return el;
}
const $ = (id) => document.getElementById(id);
const fmtDate = (v) => v ? new Date(v).toLocaleString("ru-RU", { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }) : "—";
const fmtDay = (v) => v ? new Date(v.length === 10 ? v + "T00:00:00" : v).toLocaleDateString("ru-RU") : "—";
const fmtTime = (v) => v ? new Date(v).toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit" }) : "—";
const fmtWhen = (v) => v ? new Date(v).toLocaleString("ru-RU", { weekday: "short", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit" }) : "—";
const fmtMoney = (v) => v === null || v === undefined ? "—" : Number(v).toLocaleString("ru-RU", { maximumFractionDigits: 2 }) + " ₽";
const fmtNum = (v) => v === null || v === undefined || v === "" ? "—" : Number(v).toLocaleString("ru-RU", { maximumFractionDigits: 2 });
const isoToday = () => new Date().toISOString().slice(0, 10);
function plural(n, one, few, many) {
  const r = new Intl.PluralRules("ru").select(Number(n));
  return `${fmtNum(n)} ${r === "one" ? one : r === "few" ? few : many}`;
}
function initials(name) { return (name || "?").split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]).join("").toUpperCase(); }
function badge(status, map) { const [t, c] = (map || STATUS)[status] || [status || "—", "muted"]; return h("span", { class: "badge " + c }, t); }
// заявка ребёнка, у которого ещё нет привязанного родителя
function requestBadge(r) {
  return r.status === "pending" && !r.parent ? h("span", { class: "badge warn" }, "ждёт привязки родителя") : badge(r.status, REQUEST_STATUS);
}
function ageOf(iso) {
  if (!iso) return null;
  const b = new Date(iso + "T00:00:00"); const n = new Date();
  let age = n.getFullYear() - b.getFullYear(); if (n < new Date(n.getFullYear(), b.getMonth(), b.getDate())) age--;
  return age;
}
function ageBadge(group) { return h("span", { class: "badge " + (group === "18+" ? "violet" : "neon") }, AGE_TITLES[group] || group || "—"); }

let flashTimer = 0;
function flash(msg, kind = "ok") {
  const box = $("flash");
  const el = h("div", { class: "flash " + kind }, icon(kind === "ok" ? "check" : "alert"), h("div", {}, msg));
  box.append(el);
  while (box.children.length > 3) box.firstChild.remove();
  clearTimeout(flashTimer);
  setTimeout(() => el.remove(), kind === "ok" ? 4200 : 7000);
}

function empty(text, ico = "inbox") { return h("div", { class: "empty" }, icon(ico), text || "Записей нет"); }
function table(columns, rows, actions) {
  if (!rows || !rows.length) return empty();
  return h("div", { class: "table-wrap" }, h("table", {},
    h("thead", {}, h("tr", {}, columns.map((c) => h("th", { class: c.num ? "num" : null }, c.label)), actions ? h("th") : null)),
    h("tbody", {}, rows.map((r) => h("tr", {},
      columns.map((c) => h("td", { class: (c.num ? "num " : "") + (c.cls || "") }, c.fmt ? c.fmt(r[c.key], r) : (r[c.key] ?? "—"))),
      actions ? h("td", { class: "actions" }, actions(r)) : null)))));
}
function card(title, ...body) { return h("section", { class: "card" }, title ? h("h2", {}, title) : null, ...body); }
function cardHead(title, ...right) { return h("div", { class: "card-head" }, h("h2", {}, title), h("div", { class: "row" }, ...right)); }
function stat(value, label, ico) { return h("div", { class: "stat" }, ico ? h("span", { class: "ico" }, icon(ico)) : null, h("div", { class: "v" }, value), h("div", { class: "l" }, label)); }
function kv(pairs) { return h("dl", { class: "kv" }, pairs.filter(Boolean).flatMap(([k, v]) => [h("dt", {}, k), h("dd", {}, v ?? "—")])); }
function bar(pct, cls) { return h("div", { class: "bar " + (cls || ""), role: "progressbar", "aria-valuenow": Math.round(pct || 0), "aria-valuemin": 0, "aria-valuemax": 100 },
  h("span", { style: { width: Math.max(0, Math.min(100, Number(pct) || 0)) + "%" } })); }
function ring(pct, label) { return h("div", { class: "ring", style: { "--p": Math.max(0, Math.min(100, Number(pct) || 0)) } }, h("b", {}, label ?? Math.round(pct || 0) + "%")); }
function btn(label, opts = {}) {
  return h(opts.href ? "a" : "button", { class: "btn " + (opts.cls || ""), type: opts.href ? null : "button", href: opts.href || null,
    target: opts.target || null, rel: opts.target ? "noopener" : null, disabled: opts.disabled, onclick: opts.onclick, title: opts.title || null },
    opts.icon ? icon(opts.icon) : null, label);
}
function iconBtn(name, label, onclick, pip) {
  return h("button", { class: "icon-btn", type: "button", "aria-label": label, title: label, onclick }, icon(name), pip ? h("span", { class: "pip" }) : null);
}
function chain(status) {
  const steps = [["pending", "Не сдано"], ["submitted", "Отправлено"], ["reviewing", "На проверке"], ["graded", "Оценено"]];
  const order = { pending: 0, returned: 0, submitted: 1, late: 1, reviewing: 2, graded: 3 };
  const cur = order[status] ?? 0;
  const out = [];
  steps.forEach(([key, label], i) => {
    if (i) out.push(h("i"));
    let text = label;
    let cls = i < cur ? "done" : i === cur ? "cur" : "";
    if (i === 0 && status === "returned") { text = "Возвращено на доработку"; cls = "bad"; }
    if (i === 1 && status === "late") text = "Отправлено с опозданием";
    out.push(h("span", { class: cls }, text));
  });
  return h("div", { class: "chain" }, out);
}

// вкладки: состояние запоминается, чтобы после действия открывалась та же вкладка
const tabMemory = {};
function tabs(key, defs) {
  const panel = h("div", { class: "tab-panel" });
  const list = h("div", { class: "tabs", role: "tablist" });
  let current = tabMemory[key] && defs.some((d) => d[0] === tabMemory[key]) ? tabMemory[key] : defs[0][0];
  async function show(id) {
    current = id; tabMemory[key] = id;
    list.querySelectorAll("button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.id === id)));
    const def = defs.find((d) => d[0] === id);
    panel.replaceChildren(h("div", { class: "skeleton" }));
    try {
      const content = await def[2]();
      if (current !== id) return;
      panel.replaceChildren(...[content].flat(Infinity).filter((x) => x !== null && x !== undefined && x !== false));
    } catch (e) { panel.replaceChildren(card(null, h("p", {}, e.message))); }
  }
  defs.forEach(([id, label, , count]) => list.append(h("button", { type: "button", role: "tab", "data-id": id, onclick: () => show(id) },
    label, count ? h("span", { class: "badge neon" }, count) : null)));
  show(current);
  return h("div", {}, list, panel);
}

// модальные окна
function modal(title, content, opts = {}) {
  const prevFocus = document.activeElement;
  const box = h("div", { class: "modal-box glass " + (opts.cls || ""), role: "dialog", "aria-modal": "true", "aria-label": title || "Окно" });
  const wrap = h("div", { class: "modal" }, box);
  function close() {
    document.removeEventListener("keydown", onKey);
    wrap.remove(); if (opts.onclose) opts.onclose(); if (prevFocus && prevFocus.focus) prevFocus.focus();
  }
  function onKey(e) { if (e.key === "Escape") close(); }
  if (title) box.append(h("div", { class: "modal-head" }, h("h2", {}, title), iconBtn("x", "Закрыть", close)));
  box.append(...[typeof content === "function" ? content(close) : content].flat(Infinity).filter((x) => x !== null && x !== undefined && x !== false));
  wrap.addEventListener("mousedown", (e) => { if (e.target === wrap) close(); });
  document.addEventListener("keydown", onKey);
  document.body.append(wrap);
  setTimeout(() => (box.querySelector("input, textarea, select, button.primary") || box).focus?.(), 60);
  return { close, box };
}
function field(f) {
  const common = { name: f.name, required: f.required, placeholder: f.placeholder || null, maxlength: f.maxlength || null, min: f.min ?? null,
    max: f.max ?? null, step: f.step || null, pattern: f.pattern || null };
  let input;
  if (f.type === "select") input = h("select", common, (f.options || []).map((o) => {
    const [v, t] = Array.isArray(o) ? o : [o, o];
    return h("option", { value: v, selected: String(v) === String(f.value ?? "") }, t);
  }));
  else if (f.type === "textarea") input = h("textarea", common, f.value ?? "");
  else if (f.type === "switch") return h("label", { class: "switch" }, h("input", { type: "checkbox", name: f.name, checked: !!f.value }), h("span", { class: "track" }), f.label);
  else input = h("input", { ...common, type: f.type || "text", value: f.value ?? "" });
  return h("label", {}, f.label, input, f.hint ? h("span", { class: "hint" }, f.hint) : null);
}
function formDialog(title, fields, submitLabel, onSubmit, opts = {}) {
  return modal(title, (close) => {
    const form = h("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault();
      const data = {};
      for (const f of fields) {
        const el = form.elements[f.name];
        if (!el) continue;
        if (f.type === "switch") data[f.name] = el.checked;
        else if (el.value !== "") data[f.name] = f.type === "number" ? Number(el.value) : el.value;
      }
      const b = form.querySelector("button[type=submit]");
      b.disabled = true;
      try {
        const res = await onSubmit(data);
        close();
        if (opts.ok) flash(typeof opts.ok === "function" ? opts.ok(res) : opts.ok);
        if (opts.after) opts.after(res); else await render();
      } catch (err) { flash(err.message, "error"); b.disabled = false; }
    } }, opts.intro || null, fields.map(field),
      h("div", { class: "row" }, h("button", { class: "btn " + (opts.danger ? "danger" : "primary"), type: "submit" }, submitLabel),
        h("button", { class: "btn ghost", type: "button", onclick: close }, "Отмена")));
    return form;
  }, { cls: opts.cls });
}
function confirmDialog(title, text, opts = {}) {
  return new Promise((resolve) => {
    let done = false;
    const m = modal(title, (close) => {
      const input = opts.typed ? h("input", { placeholder: opts.typed, autocomplete: "off" }) : null;
      return [h("p", { class: "muted" }, text), input ? h("label", {}, `Для подтверждения введите: ${opts.typed}`, input) : null, h("br"),
        h("div", { class: "row" },
          h("button", { class: "btn " + (opts.danger ? "danger" : "primary"), type: "button", onclick: () => {
            if (input && input.value.trim() !== opts.typed) { flash("Подтверждение не совпадает", "error"); return; }
            done = true; resolve(true); close();
          } }, opts.ok || "Подтвердить"),
          h("button", { class: "btn ghost", type: "button", onclick: close }, "Отмена"))];
    }, { onclose: () => { if (!done) resolve(false); } });
    return m;
  });
}

// ------------------------------------------------------------------ обращение к API
class ApiError extends Error { constructor(status, code, message) { super(message); this.status = status; this.code = code; } }

async function api(method, path, body) {
  const headers = { Accept: "application/json" };
  if (state.token) headers.Authorization = "Bearer " + state.token;
  if (body !== undefined) headers["Content-Type"] = "application/json";
  let resp;
  try {
    resp = await fetch(API + path, { method, headers, body: body !== undefined ? JSON.stringify(body) : undefined });
  } catch (e) {
    throw new ApiError(0, "network", "Нет связи с сервером ядра");
  }
  if (resp.status === 204) return null;
  const data = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    const err = data.error || {};
    if (resp.status === 401 && state.token) { logoutLocal(); flash(err.message || "Сеанс завершён", "error"); }
    throw new ApiError(resp.status, err.code, err.message || "Ошибка " + resp.status);
  }
  return data;
}
async function apiList(path) { const d = await api("GET", path); return Array.isArray(d) ? d : (d && d.items) || []; }
async function download(path, filename) {
  const resp = await fetch(API + path, { headers: { Authorization: "Bearer " + state.token } });
  if (!resp.ok) { const d = await resp.json().catch(() => ({})); throw new Error((d.error || {}).message || "Ошибка " + resp.status); }
  saveBlob(await resp.blob(), filename);
}
function saveBlob(blob, filename) {
  const url = URL.createObjectURL(blob);
  const a = h("a", { href: url, download: filename });
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

// выполнить действие и перерисовать экран
async function act(button, fn, okMsg) {
  if (button) button.disabled = true;
  try {
    const res = await fn();
    if (okMsg) flash(typeof okMsg === "function" ? okMsg(res) : okMsg, "ok");
    await render();
    return res;
  } catch (e) {
    flash(e.message, "error");
  } finally {
    if (button) button.disabled = false;
  }
}
function formData(form) {
  const out = {};
  for (const [k, v] of new FormData(form).entries()) if (v !== "") out[k] = v;
  return out;
}

// ------------------------------------------------------------------ внешние сервисы
// Видеохостинг «Вектор·Видео»: плеер встраивается окном (iframe), прогресс отправляет сам плеер.
function openVideo(lessonId, title) {
  modal(null, (close) => [
    h("div", { class: "row between" }, h("span", { class: "service-tag" }, icon("video"), "Вектор·Видео — видеохостинг"),
      h("div", { class: "row" }, btn("Открыть отдельно", { href: "/ext/video/" + lessonId, target: "_blank", cls: "small ghost", icon: "link" }),
        iconBtn("x", "Закрыть", close))),
    h("br"),
    h("iframe", { src: "/ext/video/" + lessonId, title: "Видеоурок: " + (title || ""), allow: "fullscreen" })], { cls: "video", onclose: () => render() });
}
// Платёжный шлюз VectorPay: переход на страницу шлюза и возврат в кабинет
function openPay(invoiceId) {
  const back = location.hash.split("?")[0] || "#/";
  location.href = "/ext/pay/" + invoiceId + "?back=" + encodeURIComponent(back);
}
// Сертификаты (просмотр, PDF и PNG) — certCard()/certificateFile() в learning.js

// ------------------------------------------------------------------ вход / выход
function saveSession(data) {
  state.token = data.token;
  state.role = data.role;
  if (data.user) { state.user = data.user; state.roles = data.user.roles; }
  store("osp_token", state.token);
  store("osp_role", state.role);
  store("osp_user", JSON.stringify(state.user));
}
function logoutLocal() {
  state.token = state.role = state.user = null; state.roles = []; state.counters = Object.create(null); state.avatar = undefined;
  ["osp_token", "osp_role", "osp_user"].forEach((k) => store(k, null));
  location.hash = "#/";
}
async function logout() {
  try { await api("POST", "/auth/logout"); } catch (e) { /* токен уже недействителен */ }
  logoutLocal();
  flash("Вы вышли из кабинета");
}

// ------------------------------------------------------------------ страницы (меню по ролям)
const PAGES = {
  guest: [["landing", "home", "Главная"], ["catalog", "book", "Каталог курсов"], ["login", "key", "Вход"], ["register", "plus", "Регистрация"]],
  student: [["dashboard", "grid", "Дашборд"], ["schedule", "calendar", "Расписание"], ["courses", "video", "Мои уроки"],
            ["library", "book", "Материалы"], ["homework", "edit", "Домашние задания"], ["grades", "target", "Оценки и итоговый тест"],
            ["reviews", "star", "Отзывы"], ["payments", "card", "Оплаты и заявки"], ["invite", "users", "Родитель"], ["rewards", "gift", "Лояльность"]],
  parent: [["dashboard", "grid", "Дашборд"], ["requests", "inbox", "Заявки"], ["enroll", "plus", "Записать ребёнка"], ["payments", "card", "Счета и оплаты"]],
  teacher: [["dashboard", "grid", "Дашборд"], ["review", "review", "Проверка ДЗ"], ["tschedule", "calendar", "Расписание"],
            ["groups", "users", "Группы и материалы"], ["library", "book", "Библиотека"], ["reviews", "star", "Отзывы обо мне"], ["treports", "chart", "Отчёт о проверке"]],
  methodist: [["dashboard", "grid", "Дашборд"], ["constructor", "layers", "Конструктор"], ["kor", "target", "Итоговые тесты"], ["library", "book", "Библиотека"], ["reviews", "star", "Отзывы"],
              ["certification", "award", "Сертификация"], ["loyalty", "gift", "Лояльность"], ["load", "flame", "Нагрузка"], ["archive", "archive", "Архив курсов"]],
  admin: [["dashboard", "db", "Состояние БД"], ["rbac", "shield", "Матрица прав"], ["backups", "refresh", "Копии и восстановление"],
          ["darchive", "archive", "Архив"], ["audit", "list", "Аудит"], ["monitoring", "activity", "Мониторинг"], ["users", "users", "Пользователи"]],
  common: [["home", "home", "Главная"], ["catalog", "book", "Каталог курсов"], ["chat", "chat", "Сообщения"], ["mail", "mail", "Почта"], ["profile", "user", "Профиль"]],
};
// внутренние экраны с параметром → пункт меню, который подсвечивается
const SUBROUTES = { course: "catalog", direction: "catalog", person: "catalog", learn: "courses", kor: "grades", child: "dashboard",
  chatwith: "chat", join: "requests", libitem: "library" };
// экраны сверх меню: урок открывают ученик (из «Мои уроки»), преподаватель (из групп) и методист (из конструктора)
const EXTRA_VIEWS = { student: ["lesson"], teacher: ["lesson"], methodist: ["lesson"] };
const PUBLIC_VIEWS = ["landing", "catalog", "course", "direction", "person", "login", "register", "join"];

const VIEWS = {};

// ------------------------------------------------------------------ публичная часть: лендинг
function courseTile(c, opts = {}) {
  const href = "#/course/" + c.course_id;
  return h("a", { class: "tile", href },
    h("div", { class: "img" }, h("img", { src: courseImage(c), alt: "", loading: "lazy", decoding: "async" }),
      h("div", { class: "badges" }, ageBadge(c.age_group), h("span", { class: "badge muted" }, c.discipline))),
    h("div", { class: "body" },
      h("h3", {}, c.title),
      h("p", {}, (c.description || c.study_plan || "").slice(0, opts.short ? 90 : 150) + ((c.description || "").length > (opts.short ? 90 : 150) ? "…" : "")),
      h("div", { class: "row small muted" }, icon("layers"), plural(c.modules_count || 0, "модуль", "модуля", "модулей"), "·",
        plural(c.lessons_count || 0, "урок", "урока", "уроков"), c.has_kor ? "· итоговый тест" : null),
      h("div", { class: "foot" }, h("span", { class: "price" }, fmtMoney(c.price)),
        h("span", { class: "small muted" }, (c.teachers || []).join(", ")))));
}

VIEWS.landing = async () => {
  const [courses, directions] = await Promise.all([apiList("/courses").catch(() => []), apiList("/directions").catch(() => [])]);
  const dirs = {};
  courses.forEach((c) => { (dirs[c.discipline] ||= []).push(c); });
  const lessons = courses.reduce((s, c) => s + (Number(c.lessons_count) || 0), 0);
  const minPrice = courses.length ? Math.min(...courses.map((c) => Number(c.price) || 0)) : null;
  const popular = [...courses].sort((a, b) => (b.students_count || 0) - (a.students_count || 0)).slice(0, 6);
  const teachers = {};
  directions.forEach((d) => (d.teachers || []).forEach((t) => { teachers[t.id] ||= t; }));
  const byAge = (groups) => courses.filter((c) => groups.includes(c.age_group)).map((c) => c.title);
  const titles = (list) => list.length ? list.slice(0, 3).join(", ") + (list.length > 3 ? " и другие" : "") : "курсы появятся в следующем наборе";
  const scrollTo = (id) => () => document.getElementById(id)?.scrollIntoView({ behavior: "smooth", block: "start" });

  const head = (small, title, ...right) => h("div", { class: "s-head" }, h("div", {}, h("small", {}, small), h("h2", {}, title)), ...right);
  const fact = (value, label) => h("div", {}, h("b", {}, value), h("span", {}, label));
  const step = (title, text) => h("li", {}, h("h3", {}, title), h("p", {}, text));
  const audience = (kind, title, text, href) => h("a", { class: "s-aud-card", href },
    h("img", { src: Covers.audience(kind), alt: "", loading: "lazy" }), h("h3", {}, title), h("p", {}, text), h("span", { class: "s-more" }, "Подобрать курс →"));
  const faq = (q, a) => h("details", {}, h("summary", {}, q), h("p", {}, a));

  const view = h("div", { class: "site" },
    h("section", { class: "s-hero" }, h("div", { class: "wrap s-hero-in" },
      h("div", {},
        h("span", { class: "s-label" }, "Онлайн-школа «Вектор» · от 7 лет до взрослых"),
        h("h1", {}, "Онлайн-курсы по программированию, языкам и математике"),
        h("p", { class: "s-lead" }, "Уроки по расписанию и в записи, домашние задания с проверкой преподавателем, итоговый контроль и сертификат."),
        h("div", { class: "s-cta" }, btn("Выбрать курс", { href: "#/catalog", cls: "primary big" }),
          btn("Как проходит обучение", { cls: "big", onclick: scrollTo("how") })),
        h("ul", { class: "s-checks" },
          h("li", {}, icon("check"), "Перед уроком — краткая теория на 5–10 минут и лёгкий тест"),
          h("li", {}, icon("check"), "Каждое задание проверяет преподаватель и оставляет комментарий"),
          h("li", {}, icon("check"), "Пропустили урок — смотрите запись в личном кабинете"),
          h("li", {}, icon("check"), "Родитель видит оценки и оплачивает обучение ребёнка"))),
      h("div", { class: "s-hero-art" }, h("img", { src: Covers.hero(), alt: "Онлайн-урок на ноутбуке: видео с преподавателем и проверенное задание" })))),

    h("div", { class: "wrap" }, h("div", { class: "s-facts" },
      fact(fmtNum(courses.length), "курсов в каталоге"),
      fact(fmtNum(directions.length || Object.keys(dirs).length), "направления"),
      fact(fmtNum(lessons), "уроков в программах"),
      fact(minPrice !== null ? "от " + fmtMoney(minPrice) : "—", "за курс"))),

    h("section", { class: "wrap s-section" },
      head("Направления", "Чему можно научиться", btn("Весь каталог", { href: "#/catalog" })),
      h("div", { class: "s-dirs" }, directions.map((d) => h("a", { class: "s-dir", href: "#/direction/" + d.slug },
        h("img", { src: dirImage(d.discipline), alt: "", loading: "lazy" }),
        h("div", { class: "s-dir-body" }, h("h3", {}, d.title), h("p", {}, d.tagline),
          h("p", { class: "small muted" }, plural(d.courses_count || 0, "курс", "курса", "курсов") + " · от " + fmtMoney(d.min_price) +
            ((d.ages || []).length ? " · " + d.ages.map((a) => AGE_TITLES[a] || a).join(", ") : "")),
          h("span", { class: "s-more" }, "Ролик, программа и преподаватели →")))))),

    popular.length ? h("section", { class: "wrap s-section" },
      head("Набор открыт", "Курсы", btn("Все курсы", { href: "#/catalog" })),
      h("div", { class: "s-courses" }, popular.map((c) => courseTile(c, { short: true })))) : null,

    h("section", { class: "s-band", id: "how" }, h("div", { class: "wrap s-section" },
      head("Как проходит обучение", "От записи до сертификата"),
      h("ol", { class: "s-steps" },
        step("Выбираете курс", "По направлению и возрасту. В карточке — программа по модулям, расписание уроков и преподаватели."),
        step("Записываетесь", "С 18 лет записываетесь и оплачиваете сами. Если меньше — курс выбираете сами, а оплачивает родитель."),
        step("Учитесь", "Уроки по расписанию и в записи, домашние задания с комментариями, баллы за активность."),
        step("Получаете сертификат", "После итогового теста сертификат выдаётся сразу: его можно скачать в PDF и проверить на сайте. Пересдавать тест можно без ограничений.")))),

    h("section", { class: "wrap s-section" },
      head("Для кого", "Курсы под ваш возраст"),
      h("div", { class: "s-aud" },
        audience("kids", "Детям 7–14 лет", titles(byAge(["7-10", "11-14"])) + ".", "#/catalog?age=11-14"),
        audience("teens", "Подросткам 15–17 лет", titles(byAge(["15-17"])) + ".", "#/catalog?age=15-17"),
        audience("adults", "Взрослым 18+", titles(byAge(["18+"])) + ". Родитель не нужен — записываетесь и оплачиваете сами.", "#/catalog?age=18%2B"))),

    h("section", { class: "wrap s-section" }, h("div", { class: "s-parents" },
      h("div", {}, h("small", { class: "s-kicker" }, "Родителям"), h("h2", {}, "Ребёнок выбирает курс, вы — оплачиваете"),
        h("p", { class: "muted" }, "Ученику младше 18 лет не нужно ждать взрослых: он сам регистрируется и выбирает курс. Вам он пришлёт ссылку и отдельно одноразовый код."),
        h("div", { class: "row" }, btn("У меня есть код от ребёнка", { href: "#/join", cls: "primary", icon: "link" }))),
      h("ol", { class: "s-steps s-steps-small" },
        step("Откройте ссылку", "Создайте аккаунт родителя или войдите в существующий."),
        step("Введите код", "Вы сразу привяжетесь к ребёнку и увидите, куда он хочет поступить."),
        step("Оплатите курс", "Ребёнок будет зачислен, а вы будете видеть его оценки и прогресс.")))),

    Object.keys(teachers).length ? h("section", { class: "wrap s-section" },
      head("Преподаватели", "Кто ведёт занятия"),
      h("p", { class: "muted" }, "Рейтинг ставят ученики, которые оплатили курс у преподавателя. Откройте профиль — там отзывы и все курсы преподавателя."),
      h("div", { class: "people" }, Object.values(teachers).sort((a, b) => (b.rating ?? 0) - (a.rating ?? 0)).map(teacherCard))) : null,

    h("section", { class: "wrap s-section" },
      head("Вопросы", "Частые вопросы"),
      h("div", { class: "s-faq" },
        faq("Мне нет 18. Как записаться на курс?", "Зарегистрируйтесь, укажите дату рождения и выберите курс. В кабинете, в разделе «Родитель», появятся ссылка и код — отправьте их родителю. После привязки он увидит вашу заявку и оплатит её."),
        faq("Мне 18 или больше. Нужен ли родитель?", "Нет. Взрослые ученики записываются и оплачивают сами. Родителя можно пригласить по желанию — смотреть ваш прогресс он сможет только с вашего разрешения."),
        faq("Что будет, если пропустить урок?", "Каждый урок доступен в записи в личном кабинете. Домашнее задание можно сдать до срока, указанного в уроке."),
        faq("Как проверяют домашние задания?", "Работу проверяет преподаватель курса: ставит балл и пишет комментарий. Если нужно исправить, задание возвращается на доработку."),
        faq("Какой документ выдаётся после курса?", "Сертификат с уникальным номером, объёмом часов и списком освоенных навыков. Он выдаётся автоматически после итогового теста; ученик и родитель скачивают его в профиле (PDF или PNG), подлинность проверяется на странице «Проверка сертификата»."),
        faq("Можно ли выбрать преподавателя?", "Да. У каждого преподавателя есть профиль с рейтингом и отзывами учеников. Отзыв может оставить только ученик, который оплатил курс и был на уроках."))),

    h("section", { class: "wrap s-section" }, h("div", { class: "s-final" },
      h("div", {}, h("h2", {}, "Готовы начать?"), h("p", {}, "Регистрация занимает пару минут, курс можно выбрать сразу.")),
      h("div", { class: "row" }, btn("Зарегистрироваться", { href: "#/register", cls: "primary big" }), btn("Смотреть каталог", { href: "#/catalog", cls: "big" })))));
  return ["Вектор — онлайн-школа", "", view];
};

// ------------------------------------------------------------------ каталог и карточка курса
VIEWS.catalog = async () => {
  const [courses, directions] = await Promise.all([apiList("/courses"), apiList("/directions").catch(() => [])]);
  const dirNote = h("div");
  const q = hashQuery();
  const sel = { dir: q.get("dir") || "", age: q.get("age") || "", q: q.get("q") || "" };
  const disciplines = [...new Set(courses.map((c) => c.discipline))].sort();
  const grid = h("div", { class: "dir-grid" });
  const count = h("span", { class: "muted small" });
  function apply() {
    const term = sel.q.trim().toLocaleLowerCase("ru");
    const list = courses.filter((c) => (!sel.dir || c.discipline === sel.dir) && (!sel.age || c.age_group === sel.age)
      && (!term || (c.title + " " + (c.description || "") + " " + (c.teachers || []).join(" ")).toLocaleLowerCase("ru").includes(term)));
    grid.replaceChildren(...(list.length ? list.map((c) => courseTile(c)) : [card(null, empty("По фильтру ничего не найдено", "search"))]));
    count.textContent = plural(list.length, "курс", "курса", "курсов");
    const dir = directions.find((d) => d.discipline === sel.dir);
    dirNote.replaceChildren(dir ? h("a", { class: "card note", href: "#/direction/" + dir.slug }, icon("video"),
      h("div", { class: "grow" }, h("b", {}, dir.title), h("div", { class: "small muted" }, dir.tagline)), h("span", { class: "btn small" }, "Ролик и подробности о направлении →")) : "");
    const p = new URLSearchParams(Object.entries(sel).filter(([, v]) => v));
    history.replaceState(null, "", "#/catalog" + (p.toString() ? "?" + p : ""));
  }
  const chipRow = (key, items) => h("div", { class: "chips" }, [["", "Все"], ...items].map(([v, t]) => {
    const c = h("button", { class: "chip", type: "button", "aria-pressed": String(sel[key] === v), onclick: () => {
      sel[key] = v; c.parentNode.querySelectorAll(".chip").forEach((x) => x.setAttribute("aria-pressed", String(x === c))); apply();
    } }, t);
    return c;
  }));
  const search = h("input", { type: "search", placeholder: "Название, тема, преподаватель…", value: sel.q, oninput: (e) => { sel.q = e.target.value; apply(); } });
  apply();
  const content = [h("div", { class: "card" }, h("div", { class: "stack" },
    h("div", { class: "row" }, h("label", { class: "grow" }, "Поиск", search), count),
    h("div", {}, h("div", { class: "hint" }, "Направление"), chipRow("dir", disciplines.map((d) => [d, d]))),
    h("div", {}, h("div", { class: "hint" }, "Возрастная группа"), chipRow("age", AGE_GROUPS.map((a) => [a, AGE_TITLES[a]]))))), dirNote, grid];
  if (!state.token) return ["Каталог курсов", "Выберите программу по интересам и возрасту", h("div", { class: "wrap section" },
    h("div", { class: "section-head" }, h("div", {}, h("span", { class: "kicker" }, "Каталог"), h("h2", {}, "Все курсы школы"))), content)];
  return ["Каталог курсов", "Выберите программу по интересам и возрасту", content];
};

async function enrollPanel(c) {
  const box = h("div", { class: "stack" });
  const add = (...xs) => box.append(...xs.filter((x) => x !== null && x !== undefined && x !== false));
  if (!state.token) {
    add(h("p", { class: "muted" }, "Чтобы записаться, создайте аккаунт. До 18 лет курс выбираете вы, а оплачивает родитель — он привяжется к вам по коду."),
      btn("Зарегистрироваться и записаться", { href: "#/register?course=" + c.course_id, cls: "primary", icon: "arrow" }),
      btn("У меня уже есть аккаунт", { href: "#/login?course=" + c.course_id, cls: "ghost" }));
    return box;
  }
  if (state.role === "student") {
    const [profile, requests] = await Promise.all([api("GET", "/profile"), apiList("/requests")]);
    const req = requests.find((r) => r.course_id === c.course_id && ["pending", "approved", "paid"].includes(r.status));
    if (req) {
      add(h("div", { class: "row" }, h("span", { class: "muted" }, "Заявка:"), requestBadge(req)));
      if (req.status === "pending" && !req.parent)
        add(h("p", { class: "muted small" }, "Заявка сохранена. Отправьте родителю ссылку и код — после привязки он увидит её и оплатит."),
          btn("Код для родителя", { href: "#/invite", cls: "primary", icon: "users" }));
      if (req.status === "approved" && req.invoice && req.invoice.status === "issued" && !profile.is_minor)
        add(btn("Оплатить " + fmtMoney(req.invoice.amount), { cls: "primary", icon: "card", onclick: () => openPay(req.invoice.id) }));
      if (req.status === "paid") add(btn("Перейти к обучению", { href: "#/learn/" + c.course_id, cls: "primary", icon: "play" }));
      return box;
    }
    if (profile.age === null || profile.age === undefined) {
      add(h("p", { class: "muted" }, "Укажите дату рождения в профиле — от неё зависит порядок записи и оплаты."), btn("Открыть профиль", { href: "#/profile", cls: "primary" }));
      return box;
    }
    if (profile.is_minor) {
      if (c.age_group === "18+") { add(h("p", {}, badge("x", { x: ["Курс только для 18+", "crit"] }))); return box; }
      const parents = profile.parents.filter((p) => p.confirmed);
      const comment = h("textarea", { placeholder: "Почему хочу на этот курс (необязательно)", maxlength: 500 });
      if (!parents.length) {
        add(h("p", { class: "muted small" }, "Вам " + profile.age + ": курс выбираете вы, оплачивает родитель. Запишитесь — заявка сохранится, " +
          "а родителю вы отправите ссылку и код. После привязки он увидит заявку и оплатит."),
          h("label", {}, "Комментарий родителю", comment),
          btn("Записаться на курс", { cls: "primary", icon: "send", onclick: async (e) => {
            const b = e.currentTarget; b.disabled = true;
            try {
              await api("POST", "/student/requests", { course_id: c.course_id, comment: comment.value || undefined });
              flash("Заявка сохранена — отправьте родителю ссылку и код");
              location.hash = "#/invite";
            } catch (err) { flash(err.message, "error"); b.disabled = false; }
          } }));
        return box;
      }
      const parentSel = h("select", {}, parents.map((p) => h("option", { value: p.parent_id }, p.name)));
      add(h("p", { class: "muted small" }, "Вам " + profile.age + " — оплатит родитель. Раздел оплаты вам недоступен, но статус заявки виден здесь и в разделе «Оплаты и заявки»."),
        parents.length > 1 ? h("label", {}, "Родитель", parentSel) : null, h("label", {}, "Комментарий родителю", comment),
        btn("Отправить заявку родителю", { cls: "primary", icon: "send", onclick: (e) => act(e.currentTarget,
          () => api("POST", "/student/requests", { course_id: c.course_id, parent_id: Number(parentSel.value), comment: comment.value || undefined }),
          (r) => "Заявка отправлена: " + r.parent + " получит письмо") }));
      return box;
    }
    add(h("p", { class: "muted small" }, "Вам " + profile.age + " — вы записываетесь и оплачиваете самостоятельно через платёжный шлюз VectorPay."),
      btn("Записаться и оплатить", { cls: "primary", icon: "card", onclick: async (e) => {
        e.currentTarget.disabled = true;
        try {
          const r = await api("POST", "/student/requests", { course_id: c.course_id });
          flash("Счёт выставлен — переходим в платёжный шлюз");
          setTimeout(() => openPay(r.invoice_id), 500);
        } catch (err) { flash(err.message, "error"); e.currentTarget.disabled = false; }
      } }));
    return box;
  }
  if (state.role === "parent") {
    const d = await api("GET", "/parent/dashboard");
    const kids = d.children.filter((k) => k.confirmed && k.is_minor);
    const adults = d.children.filter((k) => k.confirmed && !k.is_minor);
    if (!kids.length) {
      add(h("p", { class: "muted" }, adults.length ? "Ваши дети совершеннолетние — они записываются и оплачивают сами." : "Нет привязанных детей младше 18 лет."),
        btn("Профиль и связи", { href: "#/profile", cls: "ghost" }));
      return box;
    }
    if (c.age_group === "18+") { add(h("p", {}, badge("x", { x: ["Курс только для 18+", "crit"] }))); return box; }
    const kidSel = h("select", {}, kids.map((k) => h("option", { value: k.student_id }, `${k.name} (${k.age})`)));
    add(h("label", {}, "Ребёнок", kidSel),
      btn("Записать и оплатить", { cls: "primary", icon: "card", onclick: async (e) => {
        e.currentTarget.disabled = true;
        try {
          const r = await api("POST", "/parent/requests", { student_id: Number(kidSel.value), course_id: c.course_id });
          flash("Счёт выставлен — переходим в платёжный шлюз");
          setTimeout(() => openPay(r.invoice_id), 500);
        } catch (err) { flash(err.message, "error"); e.currentTarget.disabled = false; }
      } }));
    return box;
  }
  add(h("p", { class: "muted" }, "Запись на курсы доступна ученикам и родителям."));
  return box;
}

VIEWS.course = async (id) => {
  const c = await api("GET", "/courses/" + id);
  const modules = (c.modules || []).map((m, i) => h("details", { class: "module", open: i === 0 },
    h("summary", {}, h("span", { class: "num-pill" }, String(m.position || i + 1).padStart(2, "0")),
      h("div", {}, h("b", {}, m.title), h("div", { class: "small muted" }, (m.teacher ? m.teacher + " · " : "") + plural((m.lessons || []).length, "урок", "урока", "уроков"))),
      icon("chev", "chev")),
    h("div", { class: "mbody" }, m.goals ? h("p", { class: "muted small" }, m.goals) : null,
      (m.lessons || []).map((l) => h("div", { class: "lesson" }, h("span", { class: "play" }, icon("play")),
        h("div", {}, h("b", {}, l.title), h("div", { class: "small muted" }, fmtWhen(l.scheduled_at) + " · " + (l.duration_min || 45) + " мин")), h("span"))))));
  const similar = c.similar || [];
  const content = [
    h("div", { class: "course-big glass" },
      h("div", { class: "img" }, h("img", { src: courseImage(c), alt: "" })),
      h("div", { class: "body" },
        h("div", { class: "row" }, ageBadge(c.age_group), h("span", { class: "badge muted" }, c.discipline), c.has_kor ? h("span", { class: "badge violet" }, "итоговый тест и сертификат") : null),
        h("h2", {}, c.title), h("p", { class: "muted" }, c.description || c.study_plan),
        h("div", { class: "row small muted" }, plural(c.lessons_count || 0, "урок", "урока", "уроков"), c.hours ? "· " + c.hours + " ак. ч" : null, "·",
          plural(c.students_count || 0, "ученик", "ученика", "учеников"), c.starts_at ? "· старт " + fmtDay(c.starts_at) : null),
        h("div", { class: "row" }, c.direction_slug ? btn("О направлении: " + (c.direction_title || c.discipline), { href: "#/direction/" + c.direction_slug, cls: "small ghost", icon: "video" }) : null,
          c.preview_lesson_id ? btn("Пробный урок бесплатно", { cls: "small", icon: "book", onclick: () => previewDialog(c.course_id) }) : null))),
    h("br"),
    (c.teacher_list || []).length ? h("section", { class: "card" }, h("h2", {}, icon("users"), c.teacher_list.length > 1 ? "Преподаватели" : "Преподаватель"),
      h("div", { class: "people" }, c.teacher_list.map(teacherCard))) : null,
    h("section", { class: "card" }, h("h2", {}, icon("award"), "Чему научитесь, как проверяем знания и что получите"), courseOutcome(c, { full: true })),
    h("div", { class: "grid g3" },
      h("section", { class: "card span2" }, h("h2", {}, icon("layers"), "Программа курса"), modules.length ? modules : empty("Программа готовится")),
      h("section", { class: "card" }, h("h2", {}, icon("card"), "Стоимость и запись"),
        h("div", { class: "price" }, fmtMoney(c.price), h("small", {}, " за курс")),
        h("p", { class: "muted small" }, "+" + fmtNum(c.loyalty_points) + " баллов лояльности за прохождение курса"),
        await enrollPanel(c))),
    similar.length ? card("Похожие направления", h("div", { class: "rail", "data-native-scroll": "" }, similar.map((s) => courseTile(s, { short: true })))) : null];
  if (!state.token) return [c.title, "", h("div", { class: "wrap section" }, h("a", { href: "#/catalog", class: "small" }, "← Каталог"), h("br"), h("br"), content)];
  return [c.title, c.discipline + " · " + (AGE_TITLES[c.age_group] || ""), content];
};

// ------------------------------------------------------------------ вход и регистрация
const DEMO_USERS = [["Ученик 14 лет", "student1@school.ru", "Student1#2026"], ["Ученица 20 лет", "student2@school.ru", "Student2#2026"],
  ["Родитель", "parent1@school.ru", "Parent1#2026"], ["Преподаватель", "teacher1@school.ru", "Teacher1#2026"],
  ["Методист", "method@school.ru", "Method#2026"], ["Администратор БД", "admin@school.ru", "Admin#2026"]];

function authShell(title, sub, form, aside) {
  return h("div", { class: "wrap section" }, h("div", { class: "grid g2" },
    h("section", { class: "card" }, h("span", { class: "kicker" }, "Вектор · личный кабинет"), h("h2", { class: "grad" }, h("br"), title), h("p", { class: "muted" }, sub), form),
    aside));
}
async function afterLogin() {
  const q = hashQuery();
  const invite = load("osp_invite");
  if (invite && state.role === "parent") {          // родитель пришёл по ссылке ребёнка и ввёл код до входа
    store("osp_invite", null);
    try {
      const r = await api("POST", "/parent/children/link", { code: invite });
      flash(`Вы привязаны к ученику ${r.student}` + (r.requests ? ` · заявок к оплате: ${r.requests}` : ""));
      location.hash = "#/requests";
    } catch (err) { flash(err.message, "error"); location.hash = "#/join"; }
    return;
  }
  if (q.get("next") === "join" && state.role === "parent") { location.hash = "#/join"; return; }
  const course = q.get("course");
  location.hash = course ? "#/course/" + course : "#/home";
}
VIEWS.login = () => {
  const form = h("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault();
    const b = form.querySelector("button[type=submit]");
    b.disabled = true;
    try {
      const d = await api("POST", "/auth/login", formData(form));
      saveSession(d);
      flash("Добро пожаловать, " + (d.user ? d.user.full_name : ""));
      afterLogin();
    } catch (err) { flash(err.message, "error"); b.disabled = false; }
  } },
    h("label", {}, "Email", h("input", { name: "email", type: "email", required: true, autocomplete: "username" })),
    h("label", {}, "Пароль", h("input", { name: "password", type: "password", required: true, autocomplete: "current-password" })),
    h("div", { class: "row" }, h("button", { class: "btn primary", type: "submit" }, icon("key"), "Войти"), btn("Регистрация", { href: "#/register", cls: "ghost" })));
  const demo = h("section", { class: "card" }, h("h2", {}, icon("users"), "Учебный стенд"),
    h("p", { class: "muted small" }, "Демонстрационные учётные записи (пароли из README стенда). Нажмите, чтобы подставить."),
    h("div", { class: "list" }, DEMO_USERS.map(([role, email, pass]) => h("div", { class: "item clickable", onclick: () => {
      form.elements.email.value = email; form.elements.password.value = pass; form.querySelector("button[type=submit]").focus();
    } }, h("span", { class: "avatar" }, initials(role)), h("div", { class: "meta" }, h("div", { class: "t" }, role), h("div", { class: "s mono" }, email)), icon("arrow")))));
  return ["Вход", "", authShell("Вход в кабинет", "Ученик, родитель, преподаватель, методист или администратор БД — одна форма для всех ролей.", form, demo)];
};
VIEWS.register = async () => {
  const courses = await apiList("/courses").catch(() => []);
  const q = hashQuery();
  const disciplines = [...new Set(courses.map((c) => c.discipline))].sort();
  const topics = new Set();
  const savedInvite = load("osp_invite") || "";
  let role = q.get("as") === "parent" || savedInvite ? "parent" : "student";
  const hint = h("div", { class: "hint" });
  const birth = h("input", { name: "birth_date", type: "date", required: true, max: isoToday(), min: "1920-01-01" });
  // ребёнок сразу выбирает курс, на который хочет поступить
  const courseSel = h("select", { name: "course" });
  const wanted = q.get("course") || "";
  function fillCourses(age) {
    const keep = courseSel.value || wanted;
    const list = courses.filter((c) => age === null || age >= 18 || c.age_group !== "18+");
    courseSel.replaceChildren(h("option", { value: "" }, "— выберу позже —"),
      ...list.map((c) => h("option", { value: c.course_id, selected: String(c.course_id) === String(keep) }, `${c.title} · ${AGE_TITLES[c.age_group]} · ${fmtMoney(c.price)}`)));
  }
  const courseBox = h("label", {}, "Курс, на который хотите поступить", courseSel,
    h("span", { class: "hint" }, "Можно выбрать сейчас или позже в каталоге."));
  const inviteInput = h("input", { name: "invite_code", maxlength: 20, placeholder: "Например, K7QM-2XPA", autocomplete: "off", value: savedInvite, class: "mono" });
  const inviteBox = h("label", {}, "Код от ребёнка", inviteInput,
    h("span", { class: "hint" }, "Есть код из кабинета ребёнка? Введите — после регистрации вы сразу увидите его заявки. Можно оставить пустым."));
  function sync() {
    const age = ageOf(birth.value);
    courseBox.hidden = role !== "student";
    inviteBox.hidden = role !== "parent";
    fillCourses(age);
    if (age === null) hint.textContent = role === "parent" ? "" : "Если вам 18 или больше, родитель не нужен.";
    else if (role === "parent") hint.textContent = `Возраст: ${age}.`;
    else hint.textContent = age < 18
      ? `Вам ${age}: курс выбираете вы, оплачивает родитель. После регистрации вы получите код — родитель введёт его и привяжется к вам.`
      : `Вам ${age}: родитель не нужен — записывайтесь и оплачивайте сами.`;
  }
  birth.addEventListener("input", sync);
  const roleChips = h("div", { class: "chips" }, [["student", "Я ученик"], ["parent", "Я родитель"]].map(([v, t]) => {
    const c = h("button", { class: "chip", type: "button", "aria-pressed": String(v === role), onclick: () => {
      role = v; roleChips.querySelectorAll(".chip").forEach((x) => x.setAttribute("aria-pressed", String(x === c))); sync();
    } }, t);
    return c;
  }));
  const topicChips = h("div", { class: "chips" }, disciplines.map((d) => {
    const c = h("button", { class: "chip", type: "button", "aria-pressed": "false", onclick: () => {
      if (topics.has(d)) topics.delete(d); else topics.add(d); c.setAttribute("aria-pressed", String(topics.has(d)));
    } }, d);
    return c;
  }));
  const form = h("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault();
    const d = formData(form);
    if (d.password !== d.repeat) { flash("Пароли не совпадают", "error"); return; }
    const b = form.querySelector("button[type=submit]");
    b.disabled = true;
    const invite = role === "parent" ? inviteInput.value.trim() : "";
    let s;
    try {
      s = await api("POST", "/auth/register", { full_name: d.full_name, email: d.email, password: d.password, role,
        birth_date: d.birth_date, topics: [...topics], invite_code: invite || undefined });
    } catch (err) { flash(err.message, "error"); b.disabled = false; return; }
    saveSession(s);
    store("osp_invite", null);
    if (role === "parent") {
      if (s.linked) {
        flash(`Аккаунт создан. Вы привязаны к ученику ${s.linked.student}` + (s.linked.requests ? ` · заявок к оплате: ${s.linked.requests}` : ""));
        location.hash = "#/requests";
      } else { flash("Аккаунт создан. Ребёнка можно привязать по коду на дашборде"); location.hash = "#/dashboard"; }
      return;
    }
    const courseId = Number(courseSel.value);
    if (courseId) {
      try {
        const r = await api("POST", "/student/requests", { course_id: courseId });
        if (r.invoice_id) { flash("Аккаунт создан, счёт выставлен — переходим к оплате"); setTimeout(() => openPay(r.invoice_id), 500); return; }
        flash(r.next === "invite_parent" ? "Аккаунт создан, заявка сохранена. Отправьте родителю ссылку и код" : "Аккаунт создан, заявка отправлена родителю");
        location.hash = "#/invite";
        return;
      } catch (err) { flash("Аккаунт создан, но заявка не сохранилась: " + err.message, "error"); }
    }
    flash("Аккаунт создан. Письмо-приветствие — в разделе «Почта»");
    const age = ageOf(d.birth_date);
    location.hash = age !== null && age < 18 && !courseId ? "#/catalog" : "#/home";
  } },
    roleChips,
    h("label", {}, "Фамилия и имя", h("input", { name: "full_name", required: true, minlength: 5, maxlength: 200, autocomplete: "name" })),
    h("label", {}, "Email", h("input", { name: "email", type: "email", required: true, autocomplete: "email" })),
    h("label", {}, "Дата рождения", birth, hint),
    courseBox, inviteBox,
    h("div", { class: "grid g2" },
      h("label", {}, "Пароль", h("input", { name: "password", type: "password", required: true, minlength: 8, autocomplete: "new-password" })),
      h("label", {}, "Повтор пароля", h("input", { name: "repeat", type: "password", required: true, autocomplete: "new-password" }))),
    h("span", { class: "hint" }, "Пароль: от 8 символов, строчные и заглавные буквы, цифра и спецсимвол."),
    h("div", {}, h("div", { class: "hint" }, "Интересные направления — по ним соберём вашу главную страницу"), h("br"), topicChips),
    h("div", { class: "row" }, h("button", { class: "btn primary", type: "submit" }, icon("plus"), "Создать аккаунт"), btn("Уже есть аккаунт", { href: "#/login", cls: "ghost" })));
  sync();
  const aside = h("section", { class: "card" }, h("h2", {}, icon("info"), "Кто оплачивает обучение"),
    h("div", { class: "list" },
      h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("user")), h("div", { class: "meta" }, h("div", { class: "t" }, "18 лет и старше"),
        h("div", { class: "s" }, "Родитель не нужен: выбираете курс, оплачиваете и учитесь сами."))),
      h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("users")), h("div", { class: "meta" }, h("div", { class: "t" }, "До 18 лет"),
        h("div", { class: "s" }, "Курс выбираете сами, а оплачивает родитель. В кабинете появится код и ссылка — отправьте их родителю."))),
      h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("link")), h("div", { class: "meta" }, h("div", { class: "t" }, "Родителям"),
        h("div", { class: "s" }, "Получили код от ребёнка? Выберите «Я родитель» и введите его — заявки ребёнка сразу появятся у вас.")))));
  return ["Регистрация", "", authShell("Создать аккаунт", "Пара минут — и можно выбирать курс.", form, aside)];
};

// ------------------------------------------------------------------ родитель по ссылке ребёнка
VIEWS.join = () => {
  if (state.token) return ["Привязать ребёнка", "Введите код из кабинета ребёнка", [linkByCodeCard(true)]];
  const input = h("input", { name: "code", required: true, maxlength: 20, placeholder: "K7QM-2XPA", autocomplete: "off", class: "mono", value: load("osp_invite") || "" });
  const go = (where) => { const c = input.value.trim(); if (c) store("osp_invite", c); location.hash = where; };
  const form = h("form", { class: "form", onsubmit: (e) => { e.preventDefault(); go("#/register?as=parent"); } },
    h("label", {}, "Код от ребёнка", input, h("span", { class: "hint" }, "8 символов. Регистр и дефис не важны.")),
    h("div", { class: "row" }, h("button", { class: "btn primary", type: "submit" }, icon("plus"), "Создать аккаунт родителя"),
      btn("У меня уже есть аккаунт", { cls: "ghost", onclick: () => go("#/login?next=join") })));
  const aside = h("section", { class: "card" }, h("h2", {}, icon("list"), "Что будет дальше"),
    h("ol", { class: "steps-list" },
      h("li", {}, h("b", {}, "Введите код"), " — его ребёнок видит в своём кабинете, в разделе «Родитель»."),
      h("li", {}, h("b", {}, "Создайте аккаунт или войдите"), " — привязка произойдёт сразу."),
      h("li", {}, h("b", {}, "Посмотрите заявки"), " — курсы, которые выбрал ребёнок, с ценой и программой."),
      h("li", {}, h("b", {}, "Оплатите"), " — ребёнок будет зачислен, а вы будете видеть его оценки и прогресс.")));
  return ["Родителю", "", authShell("Вас пригласил ребёнок", "Привяжитесь к ребёнку, чтобы увидеть выбранные им курсы, оплатить обучение и следить за успехами.", form, aside)];
};

// ------------------------------------------------------------------ персональная главная
VIEWS.home = async () => {
  const d = await api("GET", "/home");
  const hour = new Date().getHours();
  const hello = hour < 6 ? "Доброй ночи" : hour < 12 ? "Доброе утро" : hour < 18 ? "Добрый день" : "Добрый вечер";
  const full = (state.user && state.user.full_name) || d.name || "";
  const first = full.split(" ")[1] || full;
  const quick = {
    student: [["Продолжить обучение", d.my_courses[0] ? "#/learn/" + d.my_courses[0].course_id : "#/catalog", "play"], ["Домашние задания", "#/homework", "edit"]],
    parent: [["Дети и прогресс", "#/dashboard", "users"], ["Заявки", "#/requests", "inbox"]],
    teacher: [["Очередь проверки", "#/review", "review"], ["Расписание", "#/tschedule", "calendar"]],
    methodist: [["Конструктор", "#/constructor", "layers"], ["Сертификация", "#/certification", "award"]],
    admin: [["Состояние БД", "#/dashboard", "db"], ["Аудит", "#/audit", "list"]],
  }[state.role] || [];
  const myCourse = (c) => h("a", { class: "course-big glass card hover", href: state.role === "parent" ? "#/child/" + c.student_id : state.role === "student" ? "#/learn/" + c.course_id : "#/course/" + c.course_id },
    h("div", { class: "img" }, h("img", { src: courseImage(c), alt: "" })),
    h("div", { class: "body" },
      h("div", { class: "row" }, h("span", { class: "badge muted" }, c.discipline), ageBadge(c.age_group), badge(c.enrollment_status),
        state.role === "parent" ? h("span", { class: "badge neon" }, c.student) : null),
      h("h3", {}, c.title),
      h("div", { class: "row small muted" }, (c.teachers || []).join(", "), "·", plural(c.lessons_count || 0, "урок", "урока", "уроков")),
      h("div", {}, h("div", { class: "row between small" }, h("span", { class: "muted" }, "Пройдено"), h("b", {}, (c.progress ?? 0) + "%")), bar(c.progress)),
      h("span", { class: "small" }, state.role === "parent" ? "Открыть план ребёнка →" : "Продолжить →")));
  const upcoming = d.upcoming.slice(0, 6).map((l) => h("div", { class: "item" + (state.role === "student" ? " clickable" : ""),
    onclick: state.role === "student" ? () => { location.hash = "#/lesson/" + l.lesson_id; } : null },
    h("div", { class: "when" }, h("b", {}, new Date(l.scheduled_at).getDate()), h("small", {}, new Date(l.scheduled_at).toLocaleDateString("ru-RU", { month: "short" }))),
    h("div", { class: "meta" }, h("div", { class: "t" }, l.title), h("div", { class: "s" }, l.course_title + " · " + fmtTime(l.scheduled_at) + " · " + (l.teacher || ""))),
    state.role === "student" ? h("span", { class: "play" }, icon("play")) : null));
  return ["Главная", "Ваши направления, занятия и рекомендации", [
    h("section", { class: "welcome" }, h("div", { class: "art", "aria-hidden": "true" }),
      h("span", { class: "eyebrow" }, icon("zap"), ROLE_TITLES[state.role]),
      h("h1", {}, hello + ", ", h("span", { class: "grad" }, first), "!"),
      d.disciplines.length ? h("div", { class: "row" }, h("span", { class: "muted" }, "Ваши направления:"), d.disciplines.map((x) => h("span", { class: "chip on" }, x)))
        : h("p", { class: "muted" }, "Выберите интересные направления в профиле — главная подстроится под вас."),
      h("br"), h("div", { class: "row" }, quick.map(([t, href, ico], i) => btn(t, { href, icon: ico, cls: i ? "" : "primary" })))),
    d.my_courses.length ? h("div", {}, h("div", { class: "card-head" }, h("h2", {}, state.role === "parent" ? "Курсы детей" : "Мои курсы")),
      h("div", { class: "grid g2" }, d.my_courses.map(myCourse))) : null,
    h("div", { class: "grid g2" },
      card(state.role === "teacher" ? "Мои ближайшие уроки" : "Ближайшие занятия", upcoming.length ? h("div", { class: "list" }, upcoming) : empty("Занятий в ближайшее время нет", "calendar")),
      d.recommended.length ? card("Рекомендуем в вашем направлении", h("div", { class: "list" }, d.recommended.slice(0, 4).map((c) => h("a", { class: "item", href: "#/course/" + c.course_id },
        h("span", { class: "ico-box" }, icon("book")), h("div", { class: "meta" }, h("div", { class: "t" }, c.title), h("div", { class: "s" }, AGE_TITLES[c.age_group] + " · " + fmtMoney(c.price))), icon("chev")))))
        : card("Каталог", h("p", { class: "muted" }, "Новые курсы появляются каждый сезон."), btn("Открыть каталог", { href: "#/catalog", icon: "book" }))),
    d.similar.length ? h("section", { class: "card" }, cardHead("Похожие направления — можно рассмотреть", btn("Весь каталог", { href: "#/catalog", cls: "small ghost" })),
      h("div", { class: "rail", "data-native-scroll": "" }, d.similar.map((c) => courseTile(c, { short: true })))) : null]];
};

// ------------------------------------------------------------------ профиль
VIEWS.profile = async () => {
  const [p, courses] = await Promise.all([api("GET", "/profile"), apiList("/courses").catch(() => [])]);
  const prefs = p.preferences || {};
  const topics = new Set(prefs.topics || []);
  const disciplines = [...new Set([...courses.map((c) => c.discipline), ...topics])].sort();
  const notify = prefs.notify || {};
  const mailSw = h("input", { type: "checkbox", checked: notify.email !== false });
  const gradesSw = h("input", { type: "checkbox", checked: notify.grades !== false });
  const paySw = h("input", { type: "checkbox", checked: notify.payments !== false });
  const sw = (input, label) => h("label", { class: "switch" }, input, h("span", { class: "track" }), label);
  const topicChips = h("div", { class: "chips" }, disciplines.map((d) => {
    const c = h("button", { class: "chip", type: "button", "aria-pressed": String(topics.has(d)), onclick: () => {
      if (topics.has(d)) topics.delete(d); else topics.add(d); c.setAttribute("aria-pressed", String(topics.has(d)));
    } }, d);
    return c;
  }));
  const birthForm = p.birth_date ? null : h("form", { class: "inline", onsubmit: (e) => {
    e.preventDefault();
    act(e.target.querySelector("button"), () => api("PUT", "/profile", { birth_date: e.target.elements.birth_date.value }), "Дата рождения сохранена");
  } }, h("label", {}, "Дата рождения", h("input", { name: "birth_date", type: "date", required: true, max: isoToday() })), h("button", { class: "btn primary" }, "Сохранить"));

  const links = [];
  if (state.role === "student" || state.role === "parent") {
    const isStudent = state.role === "student";
    const people = isStudent ? p.parents : p.children;
    const linkForm = h("form", { class: "inline", onsubmit: (e) => {
      e.preventDefault();
      act(e.target.querySelector("button"), () => api("POST", "/profile/links", { email: e.target.elements.email.value }), "Запрос отправлен — другая сторона получит письмо");
    } }, h("label", { class: "grow" }, isStudent ? "Email родителя" : "Email ребёнка", h("input", { name: "email", type: "email", required: true })),
      h("button", { class: "btn" }, icon("link"), "Привязать"));
    links.push(h("section", { class: "card" }, h("h2", {}, icon("users"), isStudent ? "Родители" : "Дети"),
      p.is_minor && isStudent ? h("p", { class: "muted small" }, "Вам меньше 18: курс выбираете вы, оплачивает родитель. Проще всего привязать его по коду.") : null,
      isStudent ? h("div", {}, btn("Ссылка и код для родителя", { href: "#/invite", cls: p.is_minor ? "primary small" : "small", icon: "users" }), h("br"), h("br")) : null,
      !p.is_minor && isStudent ? h("p", { class: "muted small" }, "Вам 18+: родитель не обязателен. Просмотр вашего прогресса родителем — только с вашего разрешения.") : null,
      people.length ? h("div", { class: "list" }, people.map((x) => h("div", { class: "item" },
        h("span", { class: "avatar" }, initials(x.name)),
        h("div", { class: "meta" }, h("div", { class: "t" }, x.name, x.age !== undefined && x.age !== null ? " · " + x.age : ""), h("div", { class: "s mono" }, x.email || "")),
        x.confirmed ? h("span", { class: "badge ok" }, "подтверждено") : x.requested_by_me ? h("span", { class: "badge warn" }, "ждёт подтверждения")
          : h("div", { class: "row" }, btn("Принять", { cls: "small ok", onclick: (e) => act(e.currentTarget, () => api("POST", "/profile/links/" + x.link_id, { accept: true }), "Связь подтверждена") }),
            btn("Отклонить", { cls: "small danger", onclick: (e) => act(e.currentTarget, () => api("POST", "/profile/links/" + x.link_id, { accept: false }), "Запрос отклонён") })),
        isStudent && x.confirmed && !p.is_minor ? sw(h("input", { type: "checkbox", checked: !!x.progress_access, onchange: (e) => act(null,
          () => api("PUT", `/student/parents/${x.parent_id}/access`, { allow: e.target.checked }), e.target.checked ? "Родителю разрешён просмотр прогресса" : "Доступ родителя к прогрессу закрыт") }),
          "Разрешить родителю просмотр прогресса") : null,
        !isStudent && x.confirmed && x.is_minor === false ? h("span", { class: "badge violet" }, "Совершеннолетний, оплачивает сам") : null))) : empty("Связей пока нет", "users"),
      h("br"), !isStudent ? h("div", {}, linkByCodeForm(), h("div", { class: "hint" }, "или по email — ребёнку придёт запрос на подтверждение"), h("br")) : null,
      linkForm));
  }
  const [cardSection, certSection] = await Promise.all([profileCardSection(), certificatesSection(p)]);

  const pwd = h("form", { class: "form", onsubmit: (e) => {
    e.preventDefault();
    const d = formData(e.target);
    if (d.new_password !== d.repeat) { flash("Новые пароли не совпадают", "error"); return; }
    act(e.target.querySelector("button"), () => api("PUT", "/me/password", { old_password: d.old_password, new_password: d.new_password }), "Пароль изменён");
  } },
    h("label", {}, "Текущий пароль", h("input", { name: "old_password", type: "password", autocomplete: "current-password", required: true })),
    h("div", { class: "grid g2" }, h("label", {}, "Новый пароль", h("input", { name: "new_password", type: "password", autocomplete: "new-password", required: true, minlength: 8 })),
      h("label", {}, "Повтор", h("input", { name: "repeat", type: "password", autocomplete: "new-password", required: true }))),
    h("div", {}, h("button", { class: "btn" }, icon("lock"), "Сменить пароль")));

  return ["Профиль", "Личные данные, фото, связи, уведомления и сертификаты", [
    certSection,
    cardSection,
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, h("div", { class: "row" }, avatarEl({ name: p.full_name, avatar: state.avatar }, "lg"), h("div", {}, h("h2", {}, p.full_name), h("div", { class: "muted mono small" }, p.email))),
        h("br"),
        kv([["Возраст", p.age !== null && p.age !== undefined ? h("span", {}, p.age + " ", p.is_minor ? h("span", { class: "badge neon" }, "до 18") : h("span", { class: "badge violet" }, "18+")) : "не указан"],
          ["Дата рождения", p.birth_date ? fmtDay(p.birth_date) : birthForm], ["Роли", p.roles.map((r) => ROLE_TITLES[r] || r).join(", ")],
          ["В школе с", fmtDay(p.created_at)]])),
      h("section", { class: "card" }, h("h2", {}, icon("bell"), "Темы и уведомления"),
        h("div", { class: "hint" }, "Интересные направления (главная страница и рекомендации)"), h("br"), topicChips, h("br"),
        h("div", { class: "stack" }, sw(mailSw, "Письма на почту"), sw(gradesSw, "Новые оценки и разборы"), sw(paySw, "Счета, заявки и оплаты")), h("br"),
        btn("Сохранить настройки", { cls: "primary", icon: "check", onclick: (e) => act(e.currentTarget, () => api("PUT", "/profile",
          { preferences: { topics: [...topics], notify: { email: mailSw.checked, grades: gradesSw.checked, payments: paySw.checked } } }), "Настройки сохранены") }))),
    links,
    card("Безопасность", pwd)]];
};

// ------------------------------------------------------------------ почта (внешний почтовый сервис)
VIEWS.mail = async () => {
  const letters = await apiList("/mail");
  const reader = h("section", { class: "card" });
  const list = h("div", { class: "list" });
  function open(m, el) {
    list.querySelectorAll(".letter").forEach((x) => x.classList.toggle("active", x === el));
    reader.replaceChildren(h("span", { class: "service-tag" }, icon("mail"), "Вектор·Mail"), h("h2", {}, h("br"), m.subject),
      h("div", { class: "muted small" }, "Кому: " + m.email + " · " + fmtDate(m.created_at) + " · " + (m.delivered ? "доставлено" : "в очереди")),
      h("br"), h("div", { class: "quote" }, m.body));
  }
  letters.forEach((m) => {
    const el = h("div", { class: "letter" + (m.read ? "" : " unread"), onclick: () => open(m, el) }, h("b", {}, m.subject), h("small", {}, fmtDate(m.created_at) + " · " + m.body));
    list.append(el);
  });
  if (letters[0]) open(letters[0], list.firstChild); else reader.append(empty("Писем нет", "mail"));
  const unread = letters.filter((m) => !m.read).length;
  return ["Почта", "Письма-уведомления почтового сервиса: оценки, заявки, счета, сертификаты", [
    h("div", { class: "row between" }, h("span", { class: "service-tag" }, icon("mail"), "Почтовый сервис · " + plural(unread, "непрочитанное", "непрочитанных", "непрочитанных")),
      unread ? btn("Отметить все прочитанными", { cls: "small", icon: "check", onclick: (e) => act(e.currentTarget, () => api("POST", "/mail/read"), "Письма прочитаны") }) : null),
    h("br"),
    h("div", { class: "mail" }, h("section", { class: "card" }, letters.length ? list : empty("Писем нет", "mail")), reader)]];
};

// ------------------------------------------------------------------ сообщения
async function chatView(withId) {
  const contacts = await apiList("/chat");
  const active = withId ? Number(withId) : contacts[0]?.id;
  const side = h("section", { class: "card contacts" }, h("h2", {}, "Собеседники"),
    contacts.length ? contacts.map((c) => h("a", { class: "contact" + (c.id === active ? " active" : ""), href: "#/chatwith/" + c.id },
      h("span", { class: "avatar" }, initials(c.name)), h("div", { class: "meta" }, h("b", {}, c.name), h("small", {}, c.relation)),
      c.unread ? h("span", { class: "badge neon" }, c.unread) : null))
      : empty(state.role === "student" ? "Собеседники появятся после записи на курс" : "Нет доступных собеседников", "chat"));
  let thread = h("section", { class: "card thread" }, empty("Выберите собеседника", "chat"));
  if (active) {
    const t = await api("GET", "/chat/" + active);
    const msgs = h("div", { class: "msgs", "data-native-scroll": "" }, t.messages.length ? t.messages.map((m) => h("div", { class: "msg" + (m.mine ? " mine" : "") + (m.kind !== "chat" ? " review" : "") },
      m.kind === "review_request" ? h("span", { class: "badge violet" }, "Запрос разбора задания") : m.kind === "review" ? h("span", { class: "badge violet" }, "Разбор задания") : null,
      m.kind !== "chat" ? h("br") : null, m.body, h("small", {}, fmtDate(m.at) + (m.lesson_title ? " · " + m.lesson_title : "")))) : empty("Сообщений пока нет — напишите первым", "chat"));
    const text = h("textarea", { placeholder: "Сообщение…", maxlength: 4000, required: true });
    const kind = state.role === "parent" || state.role === "student" ? h("input", { type: "checkbox" }) : null;
    const send = async (b) => {
      if (!text.value.trim()) return;
      await act(b, () => api("POST", "/chat/" + active, { body: text.value.trim(), kind: kind && kind.checked ? "review_request" : "chat" }), "Отправлено");
    };
    text.addEventListener("keydown", (e) => { if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) send(null); });
    thread = h("section", { class: "card thread" }, h("div", { class: "row between" }, h("div", { class: "row" }, h("span", { class: "avatar" }, initials(t.with.name)), h("h2", {}, t.with.name)),
      iconBtn("refresh", "Обновить", () => render())), msgs,
      h("div", { class: "composer" }, text, h("button", { class: "btn primary", type: "button", onclick: (e) => send(e.currentTarget) }, icon("send"), "Отправить")),
      kind ? h("label", { class: "switch" }, kind, h("span", { class: "track" }), "Запросить разбор задания") : null,
      h("span", { class: "hint" }, "Ctrl + Enter — отправить"));
    setTimeout(() => { msgs.scrollTop = msgs.scrollHeight; }, 50);
  }
  return ["Сообщения", state.role === "teacher" ? "Ученики и родители ваших групп (родитель совершеннолетнего — только с его согласия)" : "Переписка с преподавателями",
    h("div", { class: "chat" }, side, thread)];
}
VIEWS.chat = () => chatView(null);
VIEWS.chatwith = (id) => chatView(id);

// ------------------------------------------------------------------ навигация и отрисовка
function hashQuery() { return new URLSearchParams(location.hash.split("?")[1] || ""); }
function parseRoute() {
  const path = location.hash.replace(/^#\/?/, "").split("?")[0];
  const [name, param] = path.split("/");
  return { name: name || "", param: param || null };
}
function allowedPages() {
  if (!state.token) return PUBLIC_VIEWS;
  const own = (PAGES[state.role] || []).map((p) => p[0]);
  const subs = Object.entries(SUBROUTES).filter(([, parent]) => own.includes(parent) || PAGES.common.some((p) => p[0] === parent)).map(([s]) => s);
  return [...PAGES.common.map((p) => p[0]), ...own, ...subs, ...(EXTRA_VIEWS[state.role] || [])];
}
function setCounter(key, n) { state.counters[key] = n; const el = document.querySelector(`.nav a[data-id="${key}"] .count`); if (el) { el.textContent = n; el.hidden = !n; } }

function renderChrome(page) {
  const root = document.documentElement;
  root.dataset.surface = state.token ? "cabinet" : "public";
  // верхнее меню (гость)
  $("toplinks").replaceChildren(...[["#/", "Главная", "landing"], ["#/catalog", "Курсы", "catalog"], ["#/join", "Родителям", "join"]].map(([href, t, id]) => h("a", { href, class: id === page ? "active" : null }, t)),
    h("a", { href: "/verify", target: "_blank", rel: "noopener" }, "Проверка сертификата"));
  $("topactions").replaceChildren(btn("Войти", { href: "#/login", cls: "ghost" }), btn("Регистрация", { href: "#/register", cls: "primary" }));
  if (!state.token) return;
  // боковое меню
  const items = (list) => list.map(([id, ico, label]) => h("a", { href: "#/" + id, "data-id": id, class: id === page ? "active" : null, "aria-current": id === page ? "page" : null },
    icon(ico), h("span", {}, label), h("span", { class: "count", hidden: !state.counters[id] }, state.counters[id] || "")));
  $("nav").replaceChildren(h("div", { class: "nav-sep" }, ROLE_TITLES[state.role]), ...items(PAGES[state.role] || []),
    h("div", { class: "nav-sep" }, "Общее"), ...items(PAGES.common));
  $("brand-sub").textContent = ROLE_TITLES[state.role];
  // пользователь
  const u = state.user || {};
  const parts = [iconBtn("mail", "Почта", () => { location.hash = "#/mail"; }, state.counters.mail > 0),
    iconBtn("chat", "Сообщения", () => { location.hash = "#/chat"; }, state.counters.chat > 0)];
  if (state.roles.length > 1) {
    parts.push(h("select", { "aria-label": "Сменить роль", onchange: async (e) => {
      try {
        const data = await api("POST", "/auth/switch-role", { role: e.target.value });
        saveSession(data);
        location.hash = "#/home";
        flash("Роль: " + ROLE_TITLES[data.role]);
      } catch (err) { flash(err.message, "error"); }
    } }, state.roles.map((r) => h("option", { value: r, selected: r === state.role }, ROLE_TITLES[r]))));
  }
  parts.push(h("a", { class: "row", href: "#/profile" }, avatarEl({ name: u.full_name, avatar: state.avatar }),
    h("span", { class: "who-name" }, h("b", {}, u.full_name || ""), h("small", {}, ROLE_TITLES[state.role]))));
  parts.push(iconBtn("logout", "Выйти", logout));
  $("who").replaceChildren(...parts);
}
async function refreshCounters() {
  if (!state.token) return;
  try {
    const p = await api("GET", "/profile");
    setCounter("mail", p.unread_mail || 0); setCounter("chat", p.unread_chat || 0);
    if (state.avatar === undefined) state.avatar = (await api("GET", "/me/card").catch(() => ({}))).avatar || null;
    renderChrome(document.querySelector(".nav a.active")?.dataset.id || "");
  } catch (e) { /* не критично */ }
}

let renderVersion = 0;
let renderedKey = null;
async function render() {
  const version = ++renderVersion;
  let { name, param } = parseRoute();
  const allowed = allowedPages();
  if (!name) name = state.token ? "home" : "landing";
  if (!allowed.includes(name) || !VIEWS[name]) {
    if (state.token && PUBLIC_VIEWS.includes(name) && !["catalog", "course", "direction", "person", "join"].includes(name)) name = "home";
    else if (!VIEWS[name] || !allowed.includes(name)) name = state.token ? "home" : (["login", "register", "join"].includes(name) ? name : "landing");
    history.replaceState(null, "", "#/" + name);
  }
  const navId = state.token && (PAGES[state.role] || []).some((p) => p[0] === name) ? name : !state.token && name === "join" ? name
    : name === "lesson" ? (state.role === "student" ? "courses" : state.role === "teacher" ? "groups" : "constructor") : SUBROUTES[name] || name;
  renderChrome(navId);
  document.documentElement.dataset.nav = "closed";
  const view = $("view");
  const key = name + "/" + (param || "") + (name === "catalog" ? "" : "?" + (location.hash.split("?")[1] || ""));
  const navigate = renderedKey !== key && renderedKey?.split("?")[0] !== key.split("?")[0] || renderedKey === null;
  const scroll = window.scrollY;
  view.setAttribute("aria-busy", "true");
  try {
    const result = await VIEWS[name](param);
    if (version !== renderVersion) return;
    const [title, subtitle, ...content] = result;
    $("title").textContent = title;
    $("subtitle").textContent = subtitle || "";
    $("crumb").textContent = state.token ? (PAGES[state.role].concat(PAGES.common).find((p) => p[0] === navId) || [, , ""])[2] : "";
    document.title = name === "landing" ? "Вектор — онлайн-школа" : title + " — Вектор";
    view.replaceChildren(...content.flat(Infinity).filter(Boolean));
    window.scrollTo(0, navigate ? 0 : scroll);
    renderedKey = key;
  } catch (e) {
    if (version !== renderVersion) return;
    $("title").textContent = "Ошибка";
    $("subtitle").textContent = "";
    view.replaceChildren(card(null, h("p", {}, e.message), btn("На главную", { href: "#/" })));
    renderedKey = key;
  } finally {
    if (version === renderVersion) view.removeAttribute("aria-busy");
  }
}

async function serviceState() {
  try {
    const r = await fetch(API + "/health");
    const d = await r.json();
    const ok = d.database === "ok";
    $("svc-dot").classList.toggle("bad", !ok);
    $("svc-state").textContent = (ok ? "СУБД на связи" : "Нет связи с БД") + " · копии: " + ((STATUS[d.services.backup] || [d.services.backup])[0]);
  } catch (e) { $("svc-dot").classList.add("bad"); $("svc-state").textContent = "Ядро недоступно"; }
}

function init() {
  state.token = load("osp_token");
  state.role = load("osp_role");
  try { state.user = JSON.parse(load("osp_user") || "null"); } catch (e) { state.user = null; }
  state.roles = state.user ? state.user.roles : [];
  if (!ROLE_TITLES[state.role]) state.token = null;
  $("logo-top").append(icon("logo")); $("logo-side").append(icon("logo"));
  $("nav-toggle").append(icon("menu"));
  $("nav-toggle").addEventListener("click", () => {
    const root = document.documentElement; root.dataset.nav = root.dataset.nav === "open" ? "closed" : "open";
  });
  window.addEventListener("hashchange", () => { render().then(refreshCounters); });
  const paid = hashQuery().get("paid");
  render().then(() => { refreshCounters(); if (paid) flash("Оплата прошла: зачисление оформлено, чек — в истории оплат"); });
  serviceState();
  setInterval(() => { if (state.token && !document.hidden) refreshCounters(); }, 60000);
}
document.addEventListener("DOMContentLoaded", init);
