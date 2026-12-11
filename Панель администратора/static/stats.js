/* Панель администратора — графики страницы «Статистика» (неделя 8).
   Данные приходят в блоке <script type="application/json" id="stats-data">
   (политика CSP: script-src 'self', встроенные скрипты запрещены).
   Графики — общий модуль charts.js (тот же, что в личном кабинете):
   легенда, подсказка при наведении, переключатель «Таблица». */
"use strict";

(function () {
  document.querySelectorAll("[data-print]").forEach((b) => b.addEventListener("click", () => window.print()));
  const src = document.getElementById("stats-data");
  if (!src || typeof Charts === "undefined") return;
  const data = JSON.parse(src.textContent);

  const fmtNum = (v) => Charts.num(v);
  const pct = (v) => v === null || v === undefined ? "—" : Charts.num(v) + " %";

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }

  /* cols: [{key, label, num, fmt}] — таблица с теми же данными, что и график */
  function table(cols, rows) {
    const t = el("table");
    const tr = el("tr");
    cols.forEach((c) => tr.append(el("th", c.num ? "num" : null, c.label)));
    t.append(el("thead"));
    t.tHead.append(tr);
    const body = el("tbody");
    rows.forEach((r) => {
      const row = el("tr");
      cols.forEach((c) => row.append(el("td", c.num ? "num" : null, c.fmt ? c.fmt(r[c.key]) : (r[c.key] ?? "—"))));
      body.append(row);
    });
    t.append(body);
    const wrap = el("div", "table-wrap compact");
    wrap.append(t);
    return wrap;
  }

  function monthAxis(rows) {
    const months = rows.map((r) => r.month);
    return {
      labels: months.map((m, i) => Charts.monthLabel(m, i === 0 || m.slice(5, 7) === "01")),
      titles: months.map(Charts.monthTitle),
    };
  }
  const monthCol = { key: "month", label: "Месяц", fmt: (v) => Charts.monthTitle(v) };

  const builders = {
    revenue: (rows) => Charts.panel("Выручка и возвраты по месяцам", "Поступившие оплаты курсов и оформленные возвраты, ₽",
      Charts.columns({ ...monthAxis(rows), fmt: Charts.money, aria: "Выручка и возвраты по месяцам",
        series: [{ name: "Выручка", cls: "c1", values: rows.map((r) => r.revenue) },
                 { name: "Возвраты", cls: "c2", values: rows.map((r) => r.refunds) }] }),
      table([monthCol, { key: "payments", label: "Оплат", num: true },
        { key: "revenue", label: "Выручка", num: true, fmt: Charts.money },
        { key: "refunds", label: "Возвраты", num: true, fmt: Charts.money },
        { key: "net", label: "Чистая выручка", num: true, fmt: Charts.money },
        { key: "avg_check", label: "Средний чек", num: true, fmt: Charts.money }], rows)),

    enrollments: (rows) => Charts.panel("Зачисления и сертификаты", "Новые зачисления на курсы и выданные сертификаты по месяцам",
      Charts.line({ ...monthAxis(rows), fmt: fmtNum, aria: "Зачисления и сертификаты по месяцам",
        series: [{ name: "Зачисления", cls: "c1", values: rows.map((r) => r.enrollments) },
                 { name: "Сертификаты", cls: "c2", values: rows.map((r) => r.certificates) }] }),
      table([monthCol, { key: "enrollments", label: "Зачислений", num: true },
        { key: "certificates", label: "Сертификатов", num: true }, { key: "refunds", label: "Возвратов", num: true }], rows)),

    homework: (rows) => Charts.panel("Дисциплина выполнения заданий", "Домашние задания по месяцу срока сдачи",
      Charts.columns({ ...monthAxis(rows), stacked: true, totalLabel: "Всего с прошедшим сроком",
        aria: "Сдача домашних заданий по месяцам",
        series: [{ name: "Сдано в срок", cls: "s-good", values: rows.map((r) => r.on_time) },
                 { name: "С опозданием", cls: "s-warn", values: rows.map((r) => r.late) },
                 { name: "Не сдано", cls: "s-crit", values: rows.map((r) => r.missed) }] }),
      table([monthCol, { key: "assigned", label: "Выдано", num: true }, { key: "on_time", label: "В срок", num: true },
        { key: "late", label: "С опозданием", num: true }, { key: "missed", label: "Не сдано", num: true },
        { key: "waiting", label: "Срок не наступил", num: true },
        { key: "avg_score", label: "Средний балл", num: true, fmt: fmtNum }], rows)),

    scores: (rows) => Charts.panel("Распределение оценок", "Проверенные работы, сданные в периоде (пятибалльная шкала)",
      Charts.bars({ name: "Работ", labelWidth: 200, aria: "Распределение оценок",
        items: rows.map((r) => ({ label: `${r.grade} — ${r.title} (${r.score_range})`, value: r.works, note: pct(r.pct) })) }),
      table([{ key: "grade", label: "Оценка", num: true }, { key: "title", label: "Уровень" },
        { key: "score_range", label: "Баллы" }, { key: "works", label: "Работ", num: true },
        { key: "pct", label: "Доля", num: true, fmt: pct }], rows)),

    funnel: (rows) => Charts.panel("Воронка обучения", "Зачисления, сделанные в периоде: сколько дошло до каждого этапа",
      Charts.bars({ name: "Зачислений", labelWidth: 210, aria: "Воронка обучения",
        items: rows.map((r) => ({ label: r.title, value: r.enrollments, note: pct(r.pct) })) }),
      table([{ key: "step", label: "Шаг", num: true }, { key: "title", label: "Этап" },
        { key: "enrollments", label: "Зачислений", num: true },
        { key: "pct", label: "От записавшихся", num: true, fmt: pct }], rows)),

    loyalty: (rows) => {
      const cls = { "Базовый": "q1", "Серебряный": "q2", "Золотой": "q3" };
      return Charts.panel("Программа лояльности", "Ученики с зачислениями по уровням (сейчас)",
        Charts.segmented({ parts: rows.map((r) => ({ label: r.level, value: r.students, cls: cls[r.level] || "q2" })) }),
        table([{ key: "level", label: "Уровень" }, { key: "students", label: "Учеников", num: true },
          { key: "points", label: "Баллов всего", num: true, fmt: fmtNum }], rows));
    },
  };

  const EMPTY_TITLES = { revenue: "Выручка и возвраты по месяцам", enrollments: "Зачисления и сертификаты",
    homework: "Дисциплина выполнения заданий", scores: "Распределение оценок", funnel: "Воронка обучения",
    loyalty: "Программа лояльности" };

  document.querySelectorAll("[data-chart]").forEach((box) => {
    const key = box.dataset.chart, rows = data[key];
    if (!builders[key] || !rows) { box.remove(); return; }
    if (!rows.length) {
      const card = el("section", "card");
      card.append(el("h2", null, EMPTY_TITLES[key]), el("p", "muted", "Нет данных за период"));
      box.replaceWith(card);
      return;
    }
    box.replaceWith(builders[key](rows));
  });
})();
