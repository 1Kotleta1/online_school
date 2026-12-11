/* Страница документации: строится из /api/v1/openapi.json (без внешних библиотек). */
"use strict";
const ROLE_TITLES = { student: "Ученик", parent: "Родитель", teacher: "Преподаватель", methodist: "Методист", admin: "Администратор" };

function el(tag, cls, ...children) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  for (const c of children) e.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return e;
}

async function main() {
  const box = document.getElementById("spec");
  let spec;
  try { spec = await (await fetch("/api/v1/openapi.json")).json(); }
  catch (e) { box.textContent = "Не удалось загрузить спецификацию"; return; }
  const byTag = {};
  for (const [path, ops] of Object.entries(spec.paths)) {
    for (const [method, op] of Object.entries(ops)) (byTag[op.tags[0]] = byTag[op.tags[0]] || []).push([method, path, op]);
  }
  let total = 0;
  const sections = spec.tags.filter((t) => byTag[t.name]).map((t) => {
    const rows = byTag[t.name].map(([method, path, op]) => {
      total++;
      const body = op.requestBody ? Object.entries(op.requestBody.content["application/json"].schema.properties)
        .map(([k, v]) => k + ": " + (v.format || v.type) + (op.requestBody.content["application/json"].schema.required.includes(k) ? "" : "?")).join(", ") : "";
      const query = (op.parameters || []).filter((p) => p.in === "query").map((p) => "?" + p.name).join(" ");
      const tr = el("tr", null,
        el("td", null, el("span", "method m-" + method, method.toUpperCase())),
        el("td", "mono", path + (query ? " " + query : "")),
        el("td", null, op.summary, body ? el("div", "ep-body", "{ " + body + " }") : ""),
        el("td", null, op["x-roles"] ? op["x-roles"].map((r) => ROLE_TITLES[r]).join(", ") : "без входа"),
        el("td", "num", Object.keys(op.responses)[0]));
      return tr;
    });
    const table = el("table", null, el("thead", null, el("tr", null, el("th", null, "Метод"), el("th", null, "Адрес"),
      el("th", null, "Назначение / тело запроса"), el("th", null, "Роли"), el("th", "num", "Код"))), el("tbody", null, ...rows));
    return el("section", "card", el("h2", null, t.description), el("div", "table-wrap", table));
  });
  box.replaceChildren(el("p", "muted", `${spec.info.title}, версия ${spec.info.version}. Методов: ${total}.`), ...sections);
}
document.addEventListener("DOMContentLoaded", main);
