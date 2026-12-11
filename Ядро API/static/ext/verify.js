/* Публичный сервис проверки сертификатов: подлинность по номеру без входа в систему.
   Показываются только сведения, необходимые для проверки (ФИО в сокращённом виде формирует СУБД). */
"use strict";

const CHECK = "M4 12l5 5L20 6", X = "M6 6l12 12M18 6 6 18", SHIELD = "M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z";

async function check(no, out) {
  out.replaceChildren(h("div", { class: "spinner" }));
  try {
    const r = await extApi("GET", "/public/certificates/" + encodeURIComponent(no));
    if (r.valid) {
      out.replaceChildren(h("div", { class: "verdict ok" }, h("span", { class: "mark" }, svgIcon(CHECK)),
        h("div", {}, h("h2", {}, "Сертификат подлинный"), h("div", { class: "muted" }, "Запись найдена в реестре школы «Вектор»"))),
        h("br"),
        h("dl", { class: "kv" }, h("dt", {}, "Номер"), h("dd", { class: "mono" }, r.certificate_no), h("dt", {}, "Выдан"), h("dd", {}, r.student),
          h("dt", {}, "Курс"), h("dd", {}, r.course_title), h("dt", {}, "Направление"), h("dd", {}, r.discipline || "—"),
          h("dt", {}, "Дата выдачи"), h("dd", {}, fmtDay(r.issued_at)), h("dt", {}, "Реестр"), h("dd", {}, r.registry || "Реестр сертификатов «Вектор»"),
          h("dt", {}, "Передан в реестр"), h("dd", {}, fmtDate(r.synced_at))));
    } else {
      out.replaceChildren(h("div", { class: "verdict bad" }, h("span", { class: "mark" }, svgIcon(X)),
        h("div", {}, h("h2", {}, r.status === "revoked" ? "Сертификат отозван" : "Сертификат не найден"),
          h("div", { class: "muted" }, r.status === "revoked" ? "Документ аннулирован школой и недействителен." : "Проверьте номер: он указан на сертификате, например CERT-ENG-A2-000123"))));
    }
  } catch (e) {
    out.replaceChildren(h("div", { class: "verdict bad" }, h("span", { class: "mark" }, svgIcon(X)), h("div", {}, h("h2", {}, "Проверка не выполнена"), h("div", { class: "muted" }, e.message))));
  }
}

function main() {
  const fromPath = decodeURIComponent(location.pathname.replace(/^\/verify\/?/, ""));
  const out = h("div");
  const input = h("input", { name: "no", required: true, maxlength: 40, pattern: "[A-Za-z0-9-]+", placeholder: "CERT-ENG-A2-000123", value: fromPath, autocomplete: "off" });
  const form = h("form", { class: "verify-form", onsubmit: (e) => {
    e.preventDefault();
    const no = input.value.trim().toUpperCase();
    history.replaceState(null, "", "/verify/" + encodeURIComponent(no));
    check(no, out);
  } }, h("label", {}, "Номер сертификата", input), h("button", { class: "btn primary", type: "submit" }, "Проверить"));
  // шапка и подвал теперь в verify.html, как на основном сайте, поэтому тут только содержимое
  document.getElementById("app").replaceChildren(
    h("section", { class: "card ext-card stack" }, h("div", { class: "row" }, h("span", { class: "ico-box" }, svgIcon(SHIELD)), h("h1", {}, "Проверка сертификата")),
      h("p", { class: "muted" }, "Введите номер с сертификата или откройте ссылку из него. Вход не требуется."), form),
    h("section", { class: "card ext-card" }, out));
  if (fromPath) check(fromPath, out);
  else out.append(h("p", { class: "muted" }, "Результат появится здесь."));
}
document.addEventListener("DOMContentLoaded", main);
