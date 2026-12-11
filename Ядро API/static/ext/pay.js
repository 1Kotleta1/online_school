/* VectorPay — учебный платёжный шлюз. Показывает счёт, принимает демонстрационную карту (данные карты
   никуда не отправляются и не сохраняются), подтверждает оплату в ядре и возвращает в кабинет с чеком. */
"use strict";

const invoiceId = Number(location.pathname.split("/").pop());
const back = (() => { const b = new URLSearchParams(location.search).get("back") || "#/payments"; return /^#\/[\w/?=&-]*$/.test(b) ? b : "#/payments"; })();
const CHECK = "M4 12l5 5L20 6", LOCK = "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4";

function steps(active) {
  return h("div", { class: "pay-steps" }, ["Счёт", "Оплата", "Подтверждение банка", "Чек"].map((s, i) => h("span", { class: i <= active ? "on" : null }, (i ? "→ " : "") + s)));
}
function backUrl(paid) { return "/" + back.split("?")[0] + (paid ? "?paid=1" : ""); }

async function main() {
  const app = document.getElementById("app");
  if (!extToken()) return fail("Сеанс кабинета не найден. Войдите в кабинет и откройте счёт заново.", h("a", { class: "btn primary", href: "/#/login" }, "Войти"));
  let inv;
  try { inv = await extApi("GET", "/invoices/" + invoiceId); } catch (e) { return fail(e.message, h("a", { class: "btn", href: backUrl(false) }, "Вернуться")); }
  const head = h("div", { class: "ext-head" }, brand("VectorPay", "платёжный шлюз · тестовый режим"), h("span", { class: "badge ok" }, svgIcon(LOCK), "защищённое соединение"));
  if (inv.status !== "issued") {
    app.replaceChildren(head, h("section", { class: "card ext-card center" },
      h("h2", {}, inv.status === "paid" ? "Счёт уже оплачен" : "Счёт недоступен для оплаты"),
      h("p", { class: "muted" }, `${inv.invoice_no} · ${inv.course_title} · ${fmtMoney(inv.amount)}`),
      h("a", { class: "btn primary", href: backUrl(inv.status === "paid") }, "Вернуться в кабинет")));
    return;
  }
  const num = h("input", { inputmode: "numeric", autocomplete: "off", value: "4242 4242 4242 4242", maxlength: 19, "aria-label": "Номер карты" });
  const exp = h("input", { autocomplete: "off", value: "12/29", maxlength: 5, "aria-label": "Срок действия" });
  const cvc = h("input", { autocomplete: "off", value: "123", maxlength: 3, type: "password", "aria-label": "CVC" });
  const cardNum = h("div", { class: "num" }, num.value);
  num.addEventListener("input", () => {
    num.value = num.value.replace(/\D/g, "").slice(0, 16).replace(/(\d{4})(?=\d)/g, "$1 ");
    cardNum.textContent = (num.value + " •••• •••• •••• ••••").slice(0, 19);
  });
  const stepBox = h("div", {}, steps(1));
  const submit = h("button", { class: "btn primary big", type: "submit" }, "Оплатить " + fmtMoney(inv.amount));
  const form = h("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault();
    if (num.value.replace(/\D/g, "").length !== 16 || !/^\d\d\/\d\d$/.test(exp.value) || !/^\d{3}$/.test(cvc.value)) {
      form.prepend(h("div", { class: "badge crit" }, "Проверьте данные карты")); return;
    }
    submit.disabled = true;
    const box = h("section", { class: "card ext-card center" }, steps(2), h("div", { class: "spinner" }), h("h2", {}, "Подтверждение банком…"), h("p", { class: "muted" }, "Не закрывайте страницу"));
    app.replaceChildren(head, box);
    const tx = "VP-" + Date.now().toString(36).toUpperCase() + "-" + Math.random().toString(36).slice(2, 6).toUpperCase();
    await new Promise((r) => setTimeout(r, 1400));
    try {
      const res = await extApi("POST", `/invoices/${invoiceId}/pay`, { gateway_tx: tx });
      const paid = Object.assign({}, inv, res || {});
      let left = 6;
      const timer = h("span", {}, String(left));
      app.replaceChildren(head, h("section", { class: "card ext-card center stack" }, steps(3),
        h("div", { class: "success-ic" }, svgIcon(CHECK)), h("h2", {}, "Оплата прошла успешно"),
        h("p", { class: "muted" }, `${inv.student} зачислен(а) на курс «${inv.course_title}». Чек отправлен на почту плательщика.`),
        h("dl", { class: "kv" }, h("dt", {}, "Счёт"), h("dd", { class: "mono" }, inv.invoice_no), h("dt", {}, "Чек"), h("dd", { class: "mono" }, paid.receipt_no || "формируется"),
          h("dt", {}, "Транзакция"), h("dd", { class: "mono" }, paid.gateway_tx || tx), h("dt", {}, "Сумма"), h("dd", {}, fmtMoney(inv.amount))),
        h("a", { class: "btn primary", href: backUrl(true) }, "Вернуться в кабинет"), h("p", { class: "muted small" }, "Автоматический возврат через ", timer, " с")));
      const iv = setInterval(() => { left -= 1; timer.textContent = String(left); if (left <= 0) { clearInterval(iv); location.href = backUrl(true); } }, 1000);
    } catch (err) {
      app.replaceChildren(head, h("section", { class: "card ext-card center" }, h("h2", {}, "Оплата не прошла"), h("p", { class: "muted" }, err.message),
        h("div", { class: "row", style: { "justify-content": "center" } }, h("a", { class: "btn primary", href: location.href }, "Повторить"), h("a", { class: "btn", href: backUrl(false) }, "В кабинет"))));
    }
  } },
    h("label", {}, "Номер карты", num),
    h("div", { class: "grid g2" }, h("label", {}, "Срок", exp), h("label", {}, "CVC", cvc)),
    h("p", { class: "hint" }, "Тестовый режим учебного стенда: подставлена демонстрационная карта, реальные данные не вводите — они никуда не передаются."),
    submit,
    h("a", { class: "btn ghost", href: backUrl(false) }, "Отменить и вернуться"));
  app.replaceChildren(head, stepBox,
    h("div", { class: "pay-grid" },
      h("section", { class: "card ext-card stack" },
        h("span", { class: "muted small" }, "Счёт " + inv.invoice_no), h("h2", {}, inv.course_title),
        h("dl", { class: "kv" }, h("dt", {}, "Ученик"), h("dd", {}, inv.student), h("dt", {}, "Плательщик"), h("dd", {}, inv.payer),
          h("dt", {}, "Группа"), h("dd", {}, inv.group_name || "—"), h("dt", {}, "Выставлен"), h("dd", {}, fmtDate(inv.created_at))),
        h("div", { class: "price" }, fmtMoney(inv.amount)),
        h("div", { class: "bank-card" }, h("div", { class: "row between" }, h("span", { class: "chip-ic" }), h("b", {}, "VectorPay")), cardNum,
          h("div", { class: "row between small" }, h("span", {}, inv.payer), h("span", {}, exp.value)))),
      h("section", { class: "card ext-card" }, h("h2", {}, "Данные карты"), form)));
  exp.addEventListener("input", () => { exp.value = exp.value.replace(/[^\d]/g, "").slice(0, 4).replace(/(\d\d)(?=\d)/, "$1/"); });
}
document.addEventListener("DOMContentLoaded", main);
