/* Общие помощники страниц внешних сервисов (видеохостинг, платёжный шлюз, проверка сертификатов). */
"use strict";
const EXT_API = "/api/v1";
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
function extToken() { try { return sessionStorage.getItem("osp_token"); } catch (e) { return null; } }
async function extApi(method, path, body) {
  const headers = { Accept: "application/json" };
  const t = extToken();
  if (t) headers.Authorization = "Bearer " + t;
  if (body !== undefined) headers["Content-Type"] = "application/json";
  let r;
  try { r = await fetch(EXT_API + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }); }
  catch (e) { throw new Error("Нет связи с сервером"); }
  const d = await r.json().catch(() => ({}));
  if (!r.ok) { const err = new Error((d.error && d.error.message) || "Ошибка " + r.status); err.status = r.status; throw err; }
  return d;
}
const fmtMoney = (v) => Number(v).toLocaleString("ru-RU", { maximumFractionDigits: 2 }) + " ₽";
const fmtDate = (v) => v ? new Date(v).toLocaleString("ru-RU", { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }) : "—";
const fmtDay = (v) => v ? new Date(v).toLocaleDateString("ru-RU") : "—";
function svgIcon(d, fill) {
  const ns = "http://www.w3.org/2000/svg";
  const s = document.createElementNS(ns, "svg");
  s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("fill", fill ? "currentColor" : "none"); s.setAttribute("stroke", "currentColor");
  s.setAttribute("stroke-width", "1.8"); s.setAttribute("stroke-linecap", "round"); s.setAttribute("stroke-linejoin", "round"); s.setAttribute("aria-hidden", "true");
  const p = document.createElementNS(ns, "path"); p.setAttribute("d", d); s.append(p);
  return s;
}
function brand(name, sub) {
  return h("div", { class: "ext-brand" }, h("span", { class: "ext-logo" }, name.slice(0, 1)), h("div", {}, h("b", {}, name), h("small", {}, sub)));
}
function fail(msg, action) {
  document.getElementById("app").replaceChildren(h("section", { class: "card ext-card" }, h("h2", {}, "Не удалось открыть страницу"), h("p", { class: "muted" }, msg), action || null));
}
