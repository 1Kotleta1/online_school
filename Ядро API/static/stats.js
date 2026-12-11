/* Онлайн-школа — страницы подсистемы статистики и отчётности (неделя 8).
   Расширяет маршруты кабинета из app.js: «Статистика» (администратор, методист),
   «Моя статистика» (преподаватель), «Отчёты» (выгрузка CSV и печать),
   «Мой прогресс» (ученик), «Прогресс детей» (родитель).
   Данные — методы /api/v1/stats/* и /api/v1/reports/*; объём данных роли
   ограничивает СУБД (функции fn_stat_*). Графики — charts.js. */
"use strict";

// ------------------------------------------------------------------ период
function isoDay(dt) {
  return dt.getFullYear() + "-" + String(dt.getMonth() + 1).padStart(2, "0") + "-" + String(dt.getDate()).padStart(2, "0");
}
function presetPeriod(months) {
  const t = new Date();
  return [isoDay(new Date(t.getFullYear(), t.getMonth() - (months - 1), 1)), isoDay(t)];
}
const fmtIso = (v) => v.split("-").reverse().join(".");   // ГГГГ-ММ-ДД → ДД.ММ.ГГГГ без сдвига часового пояса
function hashQuery() { return new URLSearchParams(location.hash.split("?")[1] || ""); }
function currentPeriod() {
  const q = hashQuery();
  const [f, t] = presetPeriod(12);
  const ok = (v) => /^\d{4}-\d{2}-\d{2}$/.test(v || "");
  return [ok(q.get("from")) ? q.get("from") : f, ok(q.get("to")) ? q.get("to") : t];
}
const PERIOD_PRESETS = [["3 месяца", 3], ["6 месяцев", 6], ["12 месяцев", 12], ["2 года", 24]];

function periodFilter(page, from, to, extra) {
  const presets = h("div", { class: "presets", role: "group", "aria-label": "Период" },
    PERIOD_PRESETS.map(([label, n]) => {
      const [f, t] = presetPeriod(n);
      return h("a", { href: `#/${page}?from=${f}&to=${t}`, class: f === from && t === to ? "active" : null }, label);
    }));
  const form = h("form", { class: "inline", onsubmit: (e) => {
    e.preventDefault();
    const d = formData(e.target);
    if (d.from && d.to && d.from > d.to) { flash("Начало периода должно быть не позже конца", "error"); return; }
    location.hash = `#/${page}?from=${d.from || from}&to=${d.to || to}`;
  } },
    h("label", {}, "С", h("input", { type: "date", name: "from", value: from, required: true })),
    h("label", {}, "По", h("input", { type: "date", name: "to", value: to, required: true })),
    h("button", { class: "btn" }, "Показать"));
  return h("div", { class: "filters" }, presets, form, extra || null);
}

function printButton() {
  return h("button", { class: "btn", type: "button", onclick: () => window.print() }, "🖨 Печать");
}

// ------------------------------------------------------------------ выгрузка CSV
async function downloadReport(name, from, to) {
  let resp;
  try {
    resp = await fetch(`${API}/reports/${encodeURIComponent(name)}.csv?from=${from}&to=${to}`,
      { headers: { Authorization: "Bearer " + state.token } });
  } catch (e) { throw new Error("Нет связи с сервером ядра"); }
  if (!resp.ok) {
    const data = await resp.json().catch(() => ({}));
    throw new Error((data.error && data.error.message) || "Ошибка " + resp.status);
  }
  const blob = await resp.blob();
  const m = /filename="([^"]+)"/.exec(resp.headers.get("Content-Disposition") || "");
  const url = URL.createObjectURL(blob);
  const a = h("a", { href: url, download: m ? m[1] : name + ".csv" });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

function reportsList(items, from, to) {
  if (!items.length) return h("div", { class: "empty" }, "Отчётов нет");
  return h("div", { class: "reports" }, items.map((r) => h("div", { class: "report" },
    h("span", {}, r.title),
    h("button", { class: "btn small", type: "button", onclick: async (e) => {
      e.target.disabled = true;
      try { await downloadReport(r.name, from, to); flash(`Отчёт «${r.title}» выгружен (CSV)`); }
      catch (err) { flash(err.message, "error"); }
      finally { e.target.disabled = false; }
    } }, "⬇ CSV"))));
}

// ------------------------------------------------------------------ разделы страницы статистики
const pct = (v) => v === null || v === undefined ? "—" : fmtNum(v) + " %";

function monthAxis(rows) {
  const months = rows.map((r) => r.month);
  return {
    labels: months.map((m, i) => Charts.monthLabel(m, i === 0 || m.slice(5, 7) === "01")),
    titles: months.map(Charts.monthTitle),
  };
}
const monthCol = { key: "month", label: "Месяц", fmt: (v) => Charts.monthTitle(v) };

function revenuePanel(rows) {
  const ax = monthAxis(rows);
  return Charts.panel("Выручка и возвраты по месяцам", "Поступившие оплаты курсов и оформленные возвраты, ₽",
    Charts.columns({ ...ax, fmt: Charts.money, aria: "Выручка и возвраты по месяцам",
      series: [{ name: "Выручка", cls: "c1", values: rows.map((r) => r.revenue) },
               { name: "Возвраты", cls: "c2", values: rows.map((r) => r.refunds) }] }),
    table([monthCol, { key: "payments", label: "Оплат", num: true }, { key: "revenue", label: "Выручка", num: true, fmt: fmtMoney },
      { key: "refunds", label: "Возвраты", num: true, fmt: fmtMoney }, { key: "net", label: "Чистая выручка", num: true, fmt: fmtMoney },
      { key: "avg_check", label: "Средний чек", num: true, fmt: fmtMoney }], rows));
}

function enrollmentsPanel(rows) {
  const ax = monthAxis(rows);
  return Charts.panel("Зачисления и сертификаты", "Новые зачисления на курсы и выданные сертификаты по месяцам",
    Charts.line({ ...ax, fmt: (v) => fmtNum(v), aria: "Зачисления и сертификаты по месяцам",
      series: [{ name: "Зачисления", cls: "c1", values: rows.map((r) => r.enrollments) },
               { name: "Сертификаты", cls: "c2", values: rows.map((r) => r.certificates) }] }),
    table([monthCol, { key: "enrollments", label: "Зачислений", num: true }, { key: "certificates", label: "Сертификатов", num: true },
      { key: "refunds", label: "Возвратов", num: true }], rows));
}

function homeworkPanel(rows) {
  const ax = monthAxis(rows);
  return Charts.panel("Дисциплина выполнения заданий", "Домашние задания по месяцу срока сдачи",
    Charts.columns({ ...ax, stacked: true, totalLabel: "Всего с прошедшим сроком", aria: "Сдача домашних заданий по месяцам",
      series: [{ name: "Сдано в срок", cls: "s-good", values: rows.map((r) => r.on_time) },
               { name: "С опозданием", cls: "s-warn", values: rows.map((r) => r.late) },
               { name: "Не сдано", cls: "s-crit", values: rows.map((r) => r.missed) }] }),
    table([monthCol, { key: "assigned", label: "Выдано", num: true }, { key: "on_time", label: "В срок", num: true },
      { key: "late", label: "С опозданием", num: true }, { key: "missed", label: "Не сдано", num: true },
      { key: "waiting", label: "Срок не наступил", num: true }, { key: "avg_score", label: "Средний балл", num: true, fmt: fmtNum }], rows));
}

function scoresPanel(rows) {
  return Charts.panel("Распределение оценок", "Проверенные работы, сданные в периоде (пятибалльная шкала)",
    Charts.bars({ name: "Работ", labelWidth: 200, aria: "Распределение оценок",
      items: rows.map((r) => ({ label: `${r.grade} — ${r.title} (${r.score_range})`, value: r.works, note: pct(r.pct) })) }),
    table([{ key: "grade", label: "Оценка", num: true }, { key: "title", label: "Уровень" }, { key: "score_range", label: "Баллы" },
      { key: "works", label: "Работ", num: true }, { key: "pct", label: "Доля", num: true, fmt: pct }], rows));
}

function funnelPanel(rows) {
  return Charts.panel("Воронка обучения", "Зачисления, сделанные в периоде: сколько дошло до каждого этапа",
    Charts.bars({ name: "Зачислений", labelWidth: 210, aria: "Воронка обучения",
      items: rows.map((r) => ({ label: r.title, value: r.enrollments, note: pct(r.pct) })) }),
    table([{ key: "step", label: "Шаг", num: true }, { key: "title", label: "Этап" }, { key: "enrollments", label: "Зачислений", num: true },
      { key: "pct", label: "От записавшихся", num: true, fmt: pct }], rows));
}

function loyaltyPanel(rows) {
  const cls = { "Базовый": "q1", "Серебряный": "q2", "Золотой": "q3" };
  return Charts.panel("Программа лояльности", "Ученики с зачислениями по уровням (сейчас)",
    Charts.segmented({ parts: rows.map((r) => ({ label: r.level, value: r.students, cls: cls[r.level] || "q2" })) }),
    table([{ key: "level", label: "Уровень" }, { key: "students", label: "Учеников", num: true },
      { key: "points", label: "Баллов всего", num: true, fmt: fmtNum }], rows));
}

function coursesCard(rows, showRevenue) {
  const cols = [
    { key: "title", label: "Курс", cls: "wide" }, { key: "status", label: "Статус", fmt: (v) => badge(v) },
    { key: "enrollments", label: "Зачислений", num: true }, { key: "active", label: "Учатся", num: true },
    { key: "completed", label: "Завершили", num: true }, { key: "dropped", label: "Выбыли", num: true }];
  if (showRevenue) cols.push({ key: "revenue", label: "Выручка", num: true, fmt: Charts.money, cls: "nowrap" });
  cols.push({ key: "avg_score", label: "Ср. балл", num: true, fmt: fmtNum, cls: "nowrap" },
    { key: "on_time_pct", label: "В срок", num: true, fmt: pct, cls: "nowrap" },
    { key: "completion_pct", label: "Доля завершивших", fmt: (v) => v === null || v === undefined ? "—"
      : h("span", { class: "meter-row" }, Charts.meter(Number(v), 100, "Доля завершивших"), pct(v)) },
    { key: "certificates", label: "Сертиф.", num: true });
  return card("Курсы", h("p", { class: "muted small" },
    "Когорта — ученики, записавшиеся в выбранном периоде. Доля завершивших — среди тех, кто уже закончил обучение (с сертификатом или выбыл)."),
    h("div", { class: "compact" }, table(cols, rows)));
}

function teachersCard(rows, title) {
  return card(title, h("div", { class: "compact" }, table([
    { key: "teacher_name", label: "Преподаватель" }, { key: "courses", label: "Курсов", num: true },
    { key: "lessons_completed", label: "Проведено уроков", num: true }, { key: "lessons_cancelled", label: "Отменено", num: true },
    { key: "lessons_planned", label: "Запланировано", num: true }, { key: "works_graded", label: "Проверено работ", num: true },
    { key: "works_waiting", label: "Ждут проверки", num: true, fmt: (v) => v > 0 ? h("span", { class: "badge warn" }, v) : "0" },
    { key: "avg_score", label: "Ср. балл", num: true, fmt: fmtNum, cls: "nowrap" }, { key: "on_time_pct", label: "В срок", num: true, fmt: pct, cls: "nowrap" }], rows)));
}

function myTeacherCard(t) {
  if (!t) return card("Мои показатели", h("div", { class: "empty" }, "В периоде нет ваших уроков"));
  return card("Мои показатели", h("p", { class: "muted small" }, "Уроки за период и проверка работ по ним"), kv([
    ["Курсов", t.courses], ["Проведено уроков", t.lessons_completed], ["Отменено", t.lessons_cancelled],
    ["Запланировано", t.lessons_planned], ["Проверено работ", t.works_graded],
    ["Ждут проверки", t.works_waiting > 0 ? h("span", { class: "badge warn" }, t.works_waiting) : "0"],
    ["Средний балл", fmtNum(t.avg_score)], ["Сдано в срок", pct(t.on_time_pct)]]));
}

// ------------------------------------------------------------------ прогресс ученика
function progressBlocks(d) {
  if (!d.courses.length) return [card(null, h("div", { class: "empty" }, "Зачислений пока нет"))];
  const scores = d.scores.map((s) => Number(s.score));
  const avg = scores.length ? scores.reduce((a, b) => a + b, 0) / scores.length : null;
  const onTime = d.scores.length ? d.scores.filter((s) => s.on_time).length / d.scores.length * 100 : null;
  const out = [h("div", { class: "kpis" },
    Charts.tile({ title: "Курсов", value: d.courses.length }),
    Charts.tile({ title: "Средний балл", value: avg === null ? null : Math.round(avg * 10) / 10, metric: "avg_score" }),
    Charts.tile({ title: "Оценённые работы сданы в срок", value: onTime === null ? null : Math.round(onTime * 10) / 10, unit: "%" }),
    Charts.tile({ title: "Сертификатов", value: d.courses.filter((c) => c.certificate_no).length }))];
  for (const c of d.courses) {
    const own = d.scores.filter((s) => s.course_title === c.course_title);
    const below = c.avg_score !== null && c.min_score !== null && Number(c.avg_score) < Number(c.min_score);
    const facts = h("div", { class: "grid g2" },
      kv([["Уроки", h("span", { class: "meter-row" }, Charts.meter(c.lessons_completed, c.lessons_total, "Проведено уроков"),
            `${c.lessons_completed} из ${c.lessons_total}`)],
          ["Задания сданы", h("span", { class: "meter-row" }, Charts.meter(c.works_submitted, c.works_total, "Сдано заданий"),
            `${c.works_submitted} из ${c.works_total}, в срок ${c.works_on_time}`)],
          ["Средний балл", h("span", {}, fmtNum(c.avg_score), " ", h("span", { class: "muted" }, `(проходной ${fmtNum(c.min_score)})`), " ",
            c.avg_score === null ? "" : below ? h("span", { class: "badge crit" }, "ниже проходного") : h("span", { class: "badge ok" }, "проходной набран"))],
          ["Задолженности", c.debts ? h("span", { class: "badge warn" }, String(c.debts)) : "нет"],
          ["Сертификат", c.certificate_no ? h("span", { class: "mono" }, c.certificate_no) : "—"]]),
      own.length ? Charts.line({
        labels: own.map((s) => (s.lesson_title || "").replace(/^Занятие\s*/, "№").slice(0, 10)),
        titles: own.map((s) => `${s.lesson_title} · ${fmtDay(s.submitted_at)}${s.on_time ? "" : " (с опозданием)"}`),
        series: [{ name: "Оценка", cls: "c1", values: own.map((s) => s.score) }],
        max: 100, axis: (v) => String(v), height: 200, fmt: (v) => fmtNum(v) + " баллов",
        ref: c.min_score !== null ? { value: Number(c.min_score), label: `Проходной балл ${fmtNum(c.min_score)}` } : null,
        aria: "Оценки по курсу " + c.course_title }) : h("div", { class: "empty" }, "Оценок пока нет"));
    out.push(card(null, h("div", { class: "panel-head" }, h("h2", {}, c.course_title), badge(c.status)), facts));
  }
  return out;
}

// ------------------------------------------------------------------ маршруты
PAGES.student.push(["myprogress", "📈", "Мой прогресс"]);
PAGES.parent.splice(1, 0, ["kidsprogress", "📈", "Прогресс детей"]);
PAGES.teacher.push(["stats", "📊", "Моя статистика"], ["reports", "📄", "Отчёты"]);
PAGES.methodist.push(["stats", "📊", "Статистика"], ["reports", "📄", "Отчёты"]);
PAGES.admin.splice(1, 0, ["stats", "📊", "Статистика"], ["reports", "📄", "Отчёты"]);

Object.assign(VIEWS, {
  async stats() {
    const [from, to] = currentPeriod();
    const d = await api("GET", `/stats/dashboard?from=${from}&to=${to}`);
    const teacher = d.role === "teacher";
    const badUp = new Set(["refunds"]);
    const content = [periodFilter("stats", from, to, printButton()),
      h("div", { class: "kpis" }, d.overview.map((m) => Charts.tile(m, badUp.has(m.metric))))];
    if (d.revenue) content.push(revenuePanel(d.revenue));
    content.push(h("div", { class: "grid g2" }, enrollmentsPanel(d.enrollments), homeworkPanel(d.homework)));
    content.push(h("div", { class: "grid g2" }, scoresPanel(d.scores), d.funnel ? funnelPanel(d.funnel) : myTeacherCard(d.teachers[0])));
    if (d.loyalty) content.push(loyaltyPanel(d.loyalty));
    content.push(coursesCard(d.courses, Boolean(d.revenue)));
    if (!teacher) content.push(teachersCard(d.teachers, "Преподаватели"));
    const sub = teacher ? "Ваши уроки, курсы и работы учеников · сравнение с предыдущим периодом той же длины"
      : d.revenue ? "Вся школа, включая финансы · сравнение с предыдущим периодом той же длины"
      : "Учебная статистика школы (финансовые показатели доступны администратору)";
    return [teacher ? "Моя статистика" : "Статистика", sub, content];
  },

  async reports() {
    const [from, to] = currentPeriod();
    const data = await api("GET", "/reports");
    return ["Отчёты", "Выгрузка в CSV (открывается в Excel) и печать · каждая выгрузка записывается в журнал аудита",
      periodFilter("reports", from, to, printButton()),
      card(`Отчёты за период ${fmtIso(from)} – ${fmtIso(to)}`, reportsList(data.items, from, to)),
      card("Как получить отчёт", h("ul", {},
        h("li", {}, "выберите период и нажмите «⬇ CSV» — файл в кодировке UTF-8, разделитель «;», десятичная запятая;"),
        h("li", {}, "для печатной формы откройте «Статистика» и нажмите «🖨 Печать» (боковое меню и фильтры не печатаются);"),
        h("li", {}, "состав отчётов зависит от роли: финансовые — только администратору, преподавателю — по своим курсам.")))];
  },

  async myprogress() {
    const d = await api("GET", `/stats/students/${state.user.id}/progress`);
    return ["Мой прогресс", "Курсы, сдача заданий и динамика оценок", progressBlocks(d)];
  },

  async kidsprogress() {
    const kids = await api("GET", "/parent/children");
    const blocks = [];
    for (const k of kids.items) {
      const d = await api("GET", `/stats/students/${k.student_id}/progress`);
      blocks.push(h("h2", { class: "kid-title" }, k.student_name), ...progressBlocks(d));
    }
    return ["Прогресс детей", "Курсы, сдача заданий и оценки детей (подтверждённые связи)",
      blocks.length ? blocks : card(null, h("div", { class: "empty" }, "Связанных учеников нет"))];
  },
});
