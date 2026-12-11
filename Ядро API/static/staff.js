/* «Вектор» — экраны сотрудников: преподаватель, методист, администратор БД. */
"use strict";

function staffDashboard() {
  if (state.role === "teacher") return teacherDashboard();
  if (state.role === "methodist") return methodistDashboard();
  return adminDashboard();
}
function autoTable(rows, labels = {}, fmts = {}) {
  if (!rows || !rows.length) return empty();
  const keys = Object.keys(rows[0]);
  return table(keys.map((k) => ({ key: k, label: labels[k] || k, fmt: fmts[k] || ((v) => v === null || v === undefined ? "—" : typeof v === "object" ? JSON.stringify(v) : String(v)) })), rows);
}
const sel = (name, options, value, extra = {}) => h("select", { name, ...extra }, options.map(([v, t]) => h("option", { value: v, selected: String(v) === String(value ?? "") }, t)));
const toLocalInput = (v) => { if (!v) return ""; const d = new Date(v); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 16); };
const fromLocalInput = (v) => v ? new Date(v).toISOString() : undefined;

// ================================================================== преподаватель
async function teacherDashboard() {
  const d = await api("GET", "/teacher/dashboard");
  const q = d.queue || {};
  const w = d.workload || {};
  setCounter("review", (q.submitted || 0) + (q.late || 0));
  return ["Дашборд преподавателя", "Очередь ДЗ, сегодняшние уроки, сообщения и нагрузка", [
    h("div", { class: "kpis" }, stat((q.submitted || 0) + (q.late || 0), "работ ждут проверки", "review"), stat(q.reviewing || 0, "на проверке у вас", "eye"),
      stat(d.unread || 0, "непрочитанных сообщений", "chat"), stat(w.lessons_week ?? "—", "уроков на этой неделе", "calendar")),
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, cardHead("Очередь проверки", btn("Открыть очередь", { href: "#/review", cls: "small primary", icon: "review" })),
        kv([["Новые", q.submitted || 0], ["С опозданием", q.late ? h("span", { class: "badge crit" }, q.late) : 0], ["На проверке", q.reviewing || 0],
          ["Возвращены на доработку", q.returned || 0], ["Самая старая работа", q.oldest ? fmtDate(q.oldest) : "—"]])),
      h("section", { class: "card" }, h("h2", {}, icon("calendar"), "Уроки сегодня"),
        d.today.length ? h("div", { class: "list" }, d.today.map((l) => h("div", { class: "item" },
          h("div", { class: "when" }, h("b", {}, fmtTime(l.scheduled_at)), h("small", {}, (l.duration_min || 45) + " мин")),
          h("div", { class: "meta" }, h("div", { class: "t" }, l.title), h("div", { class: "s" }, l.course_title + " · " + plural(l.students || 0, "ученик", "ученика", "учеников"))), badge(l.status))))
          : empty("Сегодня уроков нет", "calendar"))),
    h("section", { class: "card" }, h("h2", {}, icon("activity"), "Нагрузка"),
      h("div", { class: "kpis" }, stat(w.courses ?? "—", "курсов"), stat(w.students ?? "—", "учеников"), stat(w.lessons_month ?? "—", "уроков в месяце"), stat(fmtNum(w.hours_month), "часов в месяце")),
      h("div", { class: "row" }, btn("Расписание", { href: "#/tschedule", icon: "calendar" }), btn("Группы и материалы", { href: "#/groups", icon: "users" }), btn("Сообщения", { href: "#/chat", icon: "chat" })))]];
}

function reviewCard(w) {
  const score = h("input", { type: "number", min: 0, max: 100, step: 1, required: true, placeholder: "0–100", value: w.score ?? "" });
  const comment = h("textarea", { placeholder: "Комментарий ученику: что хорошо, что исправить", maxlength: 4000 }, w.feedback || "");
  const canReview = ["submitted", "late", "reviewing", "returned", "graded"].includes(w.status);
  return h("section", { class: "card" },
    h("div", { class: "row between" }, h("div", { class: "row" }, h("span", { class: "avatar" }, initials(w.student)),
      h("div", {}, h("b", {}, w.student), h("div", { class: "small muted" }, `${w.course_title}${w.group_name ? " · " + w.group_name : ""} · ${w.module_title || ""}`))),
      h("div", { class: "row" }, w.returned_count ? h("span", { class: "badge warn" }, "возвратов: " + w.returned_count) : null, badge(w.status))),
    h("br"),
    h("h3", {}, w.lesson_title),
    w.task ? h("p", { class: "muted small" }, "Задание: " + w.task) : null,
    h("div", { class: "small muted" }, "Сдано " + fmtDate(w.submitted_at) + (w.deadline_at ? " · срок " + fmtDate(w.deadline_at) : "")),
    h("div", { class: "quote" }, w.answer_text || h("span", { class: "muted" }, "Текст ответа не приложен"), w.attachment_name ? h("div", { class: "small" }, icon("file"), " ", w.attachment_name) : null),
    (w.criteria || []).length ? h("div", { class: "small" }, h("b", {}, "Условия итогового теста: "), h("ul", {}, w.criteria.map((c) => h("li", {}, typeof c === "string" ? c : c.title || JSON.stringify(c))))) : null,
    w.min_score ? h("div", { class: "small muted" }, "Проходной средний балл курса: " + fmtNum(w.min_score)) : null,
    canReview ? h("form", { class: "form", onsubmit: (e) => {
      e.preventDefault();
      act(e.submitter || e.target.querySelector("button.primary"), () => api("POST", `/teacher/works/${w.id}/grade`, { score: Number(score.value), comment: comment.value || undefined }),
        `Оценка ${score.value} выставлена — ученик получит письмо`);
    } },
      h("div", { class: "grid g3" }, h("label", {}, "Оценка", score), h("label", { class: "span2" }, "Комментарий", comment)),
      h("div", { class: "row" },
        ["submitted", "late"].includes(w.status) ? btn("Взять на проверку", { cls: "small", icon: "eye", onclick: (e) => act(e.currentTarget, () => api("POST", `/teacher/works/${w.id}/take`), "Работа взята на проверку") }) : null,
        h("button", { class: "btn primary small", type: "submit" }, icon("check"), w.status === "graded" ? "Изменить оценку" : "Оценить"),
        w.status !== "graded" ? btn("Вернуть на доработку", { cls: "small danger", icon: "refresh", onclick: (e) => {
          if (!comment.value.trim()) { flash("Напишите в комментарии, что нужно исправить", "error"); comment.focus(); return; }
          act(e.currentTarget, () => api("POST", `/teacher/works/${w.id}/return`, { comment: comment.value.trim() }), "Работа возвращена на доработку");
        } }) : null,
        btn("Написать ученику", { href: "#/chatwith/" + w.student_id, cls: "small ghost", icon: "chat" }))) : null);
}

Object.assign(VIEWS, {
  async review() {
    const q = hashQuery();
    const f = { course: q.get("course") || "", module: q.get("module") || "", status: q.get("status") || "waiting" };
    const params = new URLSearchParams(Object.entries(f).filter(([, v]) => v));
    const d = await api("GET", "/teacher/queue?" + params);
    const go = (patch) => { const p = new URLSearchParams(Object.entries({ ...f, ...patch }).filter(([, v]) => v)); location.hash = "#/review?" + p; };
    const statuses = [["waiting", "Ждут проверки"], ["submitted", "Новые"], ["late", "С опозданием"], ["reviewing", "На проверке"], ["returned", "Возвращены"], ["graded", "Оценены"], ["all", "Все"]];
    return ["Проверка домашних заданий", "Фильтры по курсу, модулю и статусу · оценка с комментарием или возврат на доработку", [
      h("div", { class: "card" }, h("div", { class: "filters" },
        h("label", {}, "Курс", sel("course", [["", "Все курсы"], ...d.courses.map((c) => [c.id, c.title])], f.course, { onchange: (e) => go({ course: e.target.value, module: "" }) })),
        h("label", {}, "Модуль", sel("module", [["", "Все модули"], ...d.modules.filter((m) => !f.course || String(m.course_id) === f.course).map((m) => [m.id, m.title])], f.module,
          { onchange: (e) => go({ module: e.target.value }) }))),
        h("br"),
        h("div", { class: "chips" }, statuses.map(([v, t]) => h("button", { class: "chip", type: "button", "aria-pressed": String(f.status === v), onclick: () => go({ status: v }) }, t)))),
      d.items.length ? h("div", { class: "stack" }, h("div", { class: "muted small" }, plural(d.items.length, "работа", "работы", "работ")), d.items.map(reviewCard))
        : card(null, empty("Работ по фильтру нет — очередь чиста", "check"))]];
  },

  async tschedule() {
    const items = await apiList("/teacher/lessons");
    const now = Date.now();
    const upcoming = items.filter((l) => new Date(l.scheduled_at) >= now - 3 * 3600e3);
    const past = items.filter((l) => new Date(l.scheduled_at) < now - 3 * 3600e3).reverse();
    const actions = (l) => [
      btn("Видео", { cls: "small ghost", icon: "video", onclick: () => formDialog("Запись урока на видеохостинге", [{ name: "video_url", label: "Ссылка (https://…)", type: "url", value: l.video_url || "", placeholder: "https://video.vector.school/…" }],
        "Сохранить", (data) => api("PATCH", "/teacher/lessons/" + l.id, { video_url: data.video_url || null }), { ok: "Ссылка на запись сохранена" }) }),
      l.status !== "completed" ? btn("Проведён", { cls: "small ok", icon: "check", onclick: (e) => act(e.currentTarget, () => api("PATCH", "/teacher/lessons/" + l.id, { status: "completed" }), "Урок отмечен проведённым") }) : null,
      btn("Выдать ДЗ", { cls: "small", icon: "edit", onclick: () => formDialog("Выдать домашнее задание всем ученикам", [{ name: "deadline_at", label: "Срок сдачи", type: "datetime-local", required: true,
        value: toLocalInput(new Date(Date.now() + 7 * 864e5)) }], "Выдать", (data) => api("POST", `/teacher/lessons/${l.id}/homework`, { deadline_at: fromLocalInput(data.deadline_at) }),
        { ok: (r) => "Задание выдано: " + plural(r.assigned_count, "ученик", "ученика", "учеников") }) }),
      h("a", { class: "btn small ghost", href: "/ext/video/" + l.id, target: "_blank", rel: "noopener" }, icon("play"), "Плеер")];
    const cols = [{ key: "scheduled_at", label: "Когда", fmt: fmtWhen }, { key: "title", label: "Урок" }, { key: "course_title", label: "Курс" },
      { key: "status", label: "Статус", fmt: (v) => badge(v) }, { key: "to_grade", label: "К проверке", num: true, fmt: (v) => v ? h("span", { class: "badge warn" }, v) : "0" },
      { key: "homework_total", label: "ДЗ выдано", num: true }];
    return ["Расписание", "Мои уроки: запись на видеохостинге, отметка проведения, выдача ДЗ", [
      card("Предстоящие", table(cols, upcoming, actions)), card("Прошедшие", table(cols, past.slice(0, 40), actions))]];
  },

  async groups() {
    const courses = await apiList("/teacher/groups");
    if (!courses.length) return ["Группы и материалы", "", card(null, empty("Вам пока не назначены курсы", "users"))];
    return ["Группы и материалы", "Ученики по группам, модули и уроки курса, разборы заданий", tabs("tgroups", courses.map((c) => [String(c.course_id), c.title, () => [
      h("div", { class: "grid g2" }, (c.groups || []).map((g) => h("section", { class: "card" }, h("h2", {}, icon("users"), "Группа " + (g.group_name || "—"), " ", h("span", { class: "badge muted" }, g.students.length)),
        h("div", { class: "list" }, g.students.map((s) => h("div", { class: "item" }, h("span", { class: "avatar" }, initials(s.name)),
          h("div", { class: "meta" }, h("div", { class: "t" }, s.name), h("div", { class: "s" }, (s.age ?? "?") + " лет" + (s.age !== null && s.age < 18 ? " · есть родитель" : ""))),
          btn("Чат", { href: "#/chatwith/" + s.id, cls: "small ghost", icon: "chat" }))))))),
      h("section", { class: "card" }, h("h2", {}, icon("layers"), "Модули и материалы"), (c.modules || []).map((m, i) => h("details", { class: "module", open: i === 0 },
        h("summary", {}, h("span", { class: "num-pill" }, String(i + 1).padStart(2, "0")), h("div", {}, h("b", {}, m.title), h("div", { class: "small muted" }, m.goals || "")), icon("chev", "chev")),
        h("div", { class: "mbody" }, (m.lessons || []).map((l) => h("div", { class: "lesson" + (l.status === "completed" ? " done" : "") },
          h("a", { class: "play", href: "/ext/video/" + l.id, target: "_blank", rel: "noopener", "aria-label": "Открыть плеер" }, icon("play")),
          h("div", {}, h("b", {}, l.title), h("div", { class: "small muted" }, fmtWhen(l.scheduled_at) + (l.homework_task ? " · ДЗ: " + l.homework_task.slice(0, 80) : "")),
            l.mine ? null : h("div", { class: "small muted" }, "урок другого преподавателя")),
          h("div", { class: "row" }, badge(l.status), l.review_published ? h("span", { class: "badge violet" }, "разбор опубликован") : null,
            btn("Теория, тест, лекция", { href: "#/lesson/" + l.id, cls: "small ghost", icon: "book" }),
            l.mine ? btn(l.review_published ? "Изменить разбор" : "Разбор задания", { cls: "small", icon: "review", onclick: () => formDialog("Разбор задания: " + l.title,
              [{ name: "text", label: "Текст разбора (увидят все ученики урока, придёт письмо)", type: "textarea", required: true, maxlength: 8000 }], "Опубликовать",
              (data) => api("POST", `/teacher/lessons/${l.id}/review`, { text: data.text }), { ok: "Разбор опубликован" }) }) : null)))))))]]))];
  },

  async treports() {
    const r = await api("GET", "/teacher/reports");
    const t = r.total || {};
    return ["Отчёт о проверке", "Сколько проверено, время проверки, распределение оценок по группам", [
      h("div", { class: "kpis" }, stat(t.checked ?? 0, "проверено всего", "check"), stat(t.checked_30d ?? 0, "за 30 дней", "calendar"),
        stat(fmtNum(t.avg_check_hours) + " ч", "среднее время проверки", "clock"), stat(fmtNum(t.avg_score), "средняя оценка", "target"),
        stat(t.waiting ?? 0, "ждут проверки", "inbox"), stat(t.returned ?? 0, "возвращено", "refresh")),
      (r.by_month || []).length ? card("Проверено по месяцам", Charts.columns({ labels: r.by_month.map((m) => Charts.monthLabel(m.month)), titles: r.by_month.map((m) => Charts.monthTitle(m.month)), aria: "Проверено работ по месяцам",
        series: [{ name: "Проверено работ", cls: "c1", values: r.by_month.map((m) => m.checked) }] })) : null,
      (r.by_group || []).length ? card("Распределение оценок по группам", Charts.columns({ aria: "Распределение оценок по группам", labels: r.by_group.map((g) => (g.group_name || "—")), titles: r.by_group.map((g) => g.course_title + " · " + (g.group_name || "")),
        stacked: true, series: [{ name: "«5» (90+)", cls: "c1", values: r.by_group.map((g) => g.g5) }, { name: "«4» (75–89)", cls: "c2", values: r.by_group.map((g) => g.g4) },
          { name: "«3» (60–74)", cls: "c3", values: r.by_group.map((g) => g.g3) }, { name: "«2» (<60)", cls: "c4", values: r.by_group.map((g) => g.g2) }] }),
        table([{ key: "course_title", label: "Курс" }, { key: "group_name", label: "Группа" }, { key: "checked", label: "Проверено", num: true }, { key: "avg_score", label: "Средний", num: true, fmt: fmtNum },
          { key: "g5", label: "5", num: true }, { key: "g4", label: "4", num: true }, { key: "g3", label: "3", num: true }, { key: "g2", label: "2", num: true }], r.by_group)) : null]];
  },
});

// ================================================================== методист
async function methodistDashboard() {
  const d = await api("GET", "/methodist/dashboard");
  setCounter("certification", d.to_certify.length);
  return ["Дашборд методиста", "Курсы, архив, сертификаты к выдаче, нагрузка преподавателей", [
    h("div", { class: "kpis" }, stat(d.active.length, "активных курсов", "book"), stat(d.drafts, "черновиков", "edit"), stat(d.archived, "в архиве", "archive"),
      stat(d.to_certify.length, "сертификатов к выдаче", "award"), stat(d.admitted_waiting ?? 0, "допущены к итоговому тесту", "target")),
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, cardHead("Сертификаты к выдаче", btn("Сертификация", { href: "#/certification", cls: "small primary", icon: "award" })),
        d.to_certify.length ? h("div", { class: "list" }, d.to_certify.map((c) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("award")),
          h("div", { class: "meta" }, h("div", { class: "t" }, c.student), h("div", { class: "s" }, c.course_title + " · итоговый тест " + fmtNum(c.kor_score))),
          btn("Зафиксировать", { cls: "small", onclick: (e) => certify(c.enrollment_id, e.currentTarget) })))) : empty("Все сдавшие итоговый тест уже получили сертификат", "award")),
      h("section", { class: "card" }, cardHead("Нагрузка преподавателей", btn("Тепловая карта", { href: "#/load", cls: "small ghost", icon: "flame" })),
        (() => { const max = Math.max(1, ...d.teachers.map((t) => t.lessons_month || 0)); return h("div", { class: "stack" }, d.teachers.map((t) => h("div", {},
          h("div", { class: "row between small" }, h("span", {}, t.name), h("span", { class: "muted" }, `${t.courses} курс. · ${t.lessons_month} ур./мес`)), bar((t.lessons_month || 0) / max * 100, (t.lessons_month || 0) / max > .8 ? "violet" : "")))); })())),
    h("section", { class: "card" }, cardHead("Активные курсы", btn("Конструктор", { href: "#/constructor", cls: "small", icon: "layers" })),
      table([{ key: "title", label: "Курс" }, { key: "discipline", label: "Направление" }, { key: "age_group", label: "Возраст", fmt: (v) => ageBadge(v) },
        { key: "teachers", label: "Преподаватели", fmt: (v) => (v || []).join(", ") }, { key: "students_count", label: "Учеников", num: true, fmt: (v, r) => `${v}/${r.max_students ?? "∞"}` },
        { key: "lessons_count", label: "Уроков", num: true }, { key: "has_kor", label: "Итоговый тест", fmt: (v) => v ? h("span", { class: "badge ok" }, "есть") : h("span", { class: "badge muted" }, "нет") }], d.active,
      (c) => btn("Итоговый тест", { href: "#/kor/" + c.course_id, cls: "small ghost" })))]];
}
async function certify(enr, b) {
  const res = await act(b, () => api("POST", "/methodist/certification/" + enr), (r) => `Сертификат ${r.certificate_no} зафиксирован` + (r.synced ? " и передан в сервис проверки" : ""));
  return res;
}

function courseForm(c, plans, opts = {}) {
  return formDialog(c ? "Карточка курса" : "Новый курс", [
    { name: "title", label: "Название", required: true, value: c?.title, maxlength: 200 },
    { name: "study_plan_id", label: "Учебный план", type: "select", options: plans.map((p) => [p.id, p.title + " · " + p.discipline]), value: c?.study_plan_id ?? opts.plan },
    { name: "age_group", label: "Возрастная группа", type: "select", options: AGE_GROUPS.map((a) => [a, AGE_TITLES[a]]), value: c?.age_group || "11-14" },
    { name: "price", label: "Стоимость, ₽", type: "number", min: 0, step: 1, required: true, value: c?.price ?? 9900 },
    { name: "loyalty_points", label: "Баллы за завершение", type: "number", min: 0, step: 1, value: c?.loyalty_points ?? 100 },
    { name: "max_students", label: "Мест в курсе", type: "number", min: 1, step: 1, value: c?.max_students ?? 20 },
    { name: "status", label: "Статус", type: "select", options: [["draft", "Черновик"], ["published", "Опубликован"], ["archived", "В архиве"]], value: c?.status || "draft" },
    { name: "description", label: "Описание для витрины", type: "textarea", value: c?.description, maxlength: 2000 }],
  "Сохранить", (data) => api("POST", "/methodist/course-cards", { ...(c ? { id: c.course_id } : {}), ...data, study_plan_id: Number(data.study_plan_id) }), { ok: "Карточка курса сохранена", cls: "wide" });
}
function lessonForm(l, moduleId, teachers) {
  return formDialog(l ? "Урок" : "Новый урок", [
    { name: "title", label: "Тема урока", required: true, value: l?.title, maxlength: 200 },
    { name: "scheduled_at", label: "Дата и время", type: "datetime-local", required: true, value: toLocalInput(l?.scheduled_at || new Date(Date.now() + 7 * 864e5)) },
    { name: "duration_min", label: "Длительность, мин", type: "number", min: 15, max: 240, value: l?.duration_min ?? 45 },
    { name: "teacher_id", label: "Преподаватель", type: "select", options: [["", "— как у модуля —"], ...teachers.map((t) => [t.id, t.name])], value: l?.teacher_id ?? "" },
    { name: "video_url", label: "Запись урока (https://…)", type: "url", value: l?.video_url },
    { name: "homework_task", label: "Домашнее задание", type: "textarea", value: l?.homework_task, maxlength: 4000 }],
  "Сохранить", (data) => api("POST", "/methodist/lessons", { ...(l ? { id: l.id } : {}), module_id: moduleId, ...data,
    scheduled_at: fromLocalInput(data.scheduled_at), teacher_id: data.teacher_id ? Number(data.teacher_id) : undefined }), { ok: "Урок сохранён", cls: "wide" });
}
function moduleForm(m, courseId, teachers, position) {
  return formDialog(m ? "Модуль" : "Новый модуль", [
    { name: "title", label: "Название модуля", required: true, value: m?.title, maxlength: 200 },
    { name: "goals", label: "Цели модуля", type: "textarea", value: m?.goals, maxlength: 2000 },
    { name: "teacher_id", label: "Преподаватель модуля", type: "select", options: [["", "—"], ...teachers.map((t) => [t.id, t.name])], value: m?.teacher_id ?? "" },
    { name: "position", label: "Порядковый номер", type: "number", min: 1, value: m?.position ?? position }],
  "Сохранить", (data) => api("POST", "/methodist/modules", { ...(m ? { id: m.id } : { course_id: courseId }), ...data, teacher_id: data.teacher_id ? Number(data.teacher_id) : undefined }), { ok: "Модуль сохранён" });
}

Object.assign(VIEWS, {
  async constructor() {
    const d = await api("GET", "/methodist/constructor");
    const plans = d.plans.filter((p) => !p.archived_at);
    const planForm = (p) => formDialog(p ? "Учебный план" : "Новый учебный план", [
      { name: "title", label: "Название", required: true, value: p?.title }, { name: "discipline", label: "Направление (дисциплина)", required: true, value: p?.discipline },
      { name: "min_score", label: "Проходной средний балл", type: "number", min: 0, max: 100, value: p?.min_score ?? 60 }],
    "Сохранить", (data) => api("POST", "/methodist/plans", { ...(p ? { id: p.id } : {}), ...data }), { ok: "Учебный план сохранён" });
    const courseBlock = (c) => h("details", { class: "module" },
      h("summary", {}, ageBadge(c.age_group), h("div", {}, h("b", {}, c.title), h("div", { class: "small muted" }, `${fmtMoney(c.price)} · ${c.modules.length} мод. · ${c.lessons_count || 0} ур. · ${(c.teachers || []).join(", ") || "без преподавателя"}`)),
        h("div", { class: "row" }, badge(c.status), icon("chev", "chev"))),
      h("div", { class: "mbody stack" },
        h("div", { class: "row" }, btn("Карточка курса", { cls: "small", icon: "edit", onclick: () => courseForm(c, plans) }),
          btn("Модуль", { cls: "small", icon: "plus", onclick: () => moduleForm(null, c.course_id, d.teachers, c.modules.length + 1) }),
          btn("Итоговый тест", { href: "#/kor/" + c.course_id, cls: "small ghost", icon: "target" }), btn("Витрина", { href: "#/course/" + c.course_id, cls: "small ghost", icon: "eye" })),
        c.modules.map((m) => h("div", { class: "card" },
          h("div", { class: "row between" }, h("div", {}, h("b", {}, `${m.position || ""}. ${m.title}`), h("div", { class: "small muted" }, (m.teacher ? m.teacher + " · " : "") + (m.goals || ""))),
            h("div", { class: "row" }, btn("Урок", { cls: "small", icon: "plus", onclick: () => lessonForm(null, m.id, d.teachers) }),
              iconBtn("edit", "Изменить модуль", () => moduleForm(m, c.course_id, d.teachers)),
              iconBtn("trash", "Удалить модуль", async () => { if (await confirmDialog("Удалить модуль?", `«${m.title}» будет удалён вместе с непроведёнными уроками.`, { danger: true, ok: "Удалить" })) act(null, () => api("DELETE", "/methodist/modules/" + m.id), "Модуль удалён"); }))),
          (m.lessons || []).length ? table([{ key: "scheduled_at", label: "Когда", fmt: fmtDate }, { key: "title", label: "Урок" }, { key: "teacher", label: "Преподаватель" },
            { key: "homework_task", label: "ДЗ", fmt: (v, r) => v ? h("span", { class: "badge neon", title: v }, "есть · " + (r.hw_count || 0)) : "—" }, { key: "video_url", label: "Видео", fmt: (v) => v ? h("span", { class: "badge ok" }, "есть") : "—" },
            { key: "status", label: "Статус", fmt: (v) => badge(v) }], m.lessons, (l) => [iconBtn("book", "Теория, тест и лекция урока", () => { location.hash = "#/lesson/" + l.id; }),
            iconBtn("edit", "Изменить урок", () => lessonForm(l, m.id, d.teachers)),
            iconBtn("trash", "Удалить урок", async () => { if (await confirmDialog("Удалить урок?", `«${l.title}» будет удалён.`, { danger: true, ok: "Удалить" })) act(null, () => api("DELETE", "/methodist/lessons/" + l.id), "Урок удалён"); })])
            : h("p", { class: "muted small" }, "Уроков нет"))),
        c.unassigned_lessons ? h("p", { class: "small muted" }, "Уроков вне модулей: " + c.unassigned_lessons) : null));
    return ["Конструктор курсов", "Учебные планы → курсы → модули → уроки и ДЗ · преподаватели · возрастные группы 7–10 / 11–14 / 15–17 / 18+", [
      h("div", { class: "row" }, btn("Учебный план", { cls: "primary", icon: "plus", onclick: () => planForm(null) }), btn("Курс", { icon: "plus", onclick: () => courseForm(null, plans) })),
      h("br"),
      plans.length ? tabs("constructor", plans.map((p) => [String(p.id), p.title, () => [
        h("section", { class: "card" }, h("div", { class: "row between" }, h("div", {}, h("h2", {}, p.title), h("div", { class: "muted small" }, `${p.discipline} · методист ${p.methodist || "—"} · проходной балл ${fmtNum(p.min_score)}`)),
          h("div", { class: "row" }, btn("Изменить план", { cls: "small ghost", icon: "edit", onclick: () => planForm(p) }), btn("Курс в план", { cls: "small", icon: "plus", onclick: () => courseForm(null, plans, { plan: p.id }) })))),
        p.courses.filter((c) => c.status !== "archived").length ? h("div", { class: "stack" }, p.courses.filter((c) => c.status !== "archived").map(courseBlock)) : card(null, empty("В плане нет курсов", "book"))], p.courses.length]))
        : card(null, empty("Учебных планов нет", "layers"))]];
  },

  async certification() {
    const d = await api("GET", "/methodist/certification");
    setCounter("certification", d.admitted.filter((a) => a.kor && a.kor.passed && !a.certificate_no).length);
    return ["Сертификация", "Фиксация сертификата: номер и дата передаются в публичный сервис проверки", [
      card("Сдали итоговый тест — ждут сертификата", table([{ key: "student", label: "Ученик" }, { key: "course_title", label: "Курс" }, { key: "avg_score", label: "Средний за ДЗ", num: true, fmt: fmtNum },
        { key: "kor", label: "Итоговый тест", fmt: (k) => k && k.passed ? h("span", { class: "badge ok" }, "сдан · " + fmtNum(k.best_score)) : k && k.admitted ? h("span", { class: "badge neon" }, "допущен") : h("span", { class: "badge muted" }, "нет допуска") }],
      d.admitted, (a) => a.kor && a.kor.passed && !a.certificate_no ? btn("Зафиксировать сертификат", { cls: "small primary", icon: "award", onclick: (e) => certify(a.enrollment_id, e.currentTarget) }) : null)),
      card("Выданные сертификаты", table([{ key: "certificate_no", label: "Номер", cls: "mono" }, { key: "student", label: "Ученик" }, { key: "course_title", label: "Курс" },
        { key: "issued_at", label: "Выдан", fmt: fmtDay }, { key: "synced", label: "Сервис проверки", fmt: (v, r) => v ? h("span", { class: "badge ok" }, "передан " + fmtDate(r.synced_at)) : h("span", { class: "badge warn" }, "в очереди") },
        { key: "status", label: "Статус", fmt: (v) => badge(v) }], d.issued, (c) => btn("Проверка", { href: "/verify/" + encodeURIComponent(c.certificate_no), target: "_blank", cls: "small ghost", icon: "shield" })))]];
  },

  async loyalty() {
    const d = await api("GET", "/methodist/loyalty");
    return ["Правила лояльности", "Баллы за действия ученика, уровни и акции-множители", [
      h("div", { class: "grid g3" },
        h("section", { class: "card span2" }, h("h2", {}, icon("star"), "Правила начисления"),
          table([{ key: "title", label: "Действие" }, { key: "code", label: "Код", cls: "mono" }, { key: "awarded", label: "Начислено раз", num: true },
            { key: "points", label: "Баллы", fmt: (v, r) => h("input", { type: "number", value: v, min: 0, max: 10000, class: "compact", "aria-label": "Баллы",
              onchange: (e) => act(null, () => api("PUT", "/methodist/loyalty/rules/" + r.code, { points: Number(e.target.value) }), "Баллы правила обновлены") }) },
            { key: "active", label: "Активно", fmt: (v, r) => h("label", { class: "switch" }, h("input", { type: "checkbox", checked: v,
              onchange: (e) => act(null, () => api("PUT", "/methodist/loyalty/rules/" + r.code, { active: e.target.checked }), e.target.checked ? "Правило включено" : "Правило выключено") }), h("span", { class: "track" })) }], d.rules)),
        h("section", { class: "card" }, h("h2", {}, icon("award"), "Уровни"), h("div", { class: "list" }, d.levels.map((l) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("star")),
          h("div", { class: "meta" }, h("div", { class: "t" }, l.level)), h("b", {}, plural(l.students, "ученик", "ученика", "учеников"))))))),
      h("section", { class: "card" }, cardHead("Акции", btn("Новая акция", { cls: "small primary", icon: "plus", onclick: () => promoForm(null) })),
        table([{ key: "title", label: "Акция" }, { key: "multiplier", label: "Множитель", num: true, fmt: (v) => "×" + fmtNum(v) }, { key: "starts_on", label: "С", fmt: fmtDay },
          { key: "ends_on", label: "По", fmt: fmtDay }, { key: "active", label: "Статус", fmt: (v) => v ? h("span", { class: "badge ok" }, "активна") : h("span", { class: "badge muted" }, "выключена") }], d.promos,
        (p) => [btn("Изменить", { cls: "small ghost", onclick: () => promoForm(p) }),
          btn(p.active ? "Выключить" : "Включить", { cls: "small", onclick: (e) => act(e.currentTarget, () => api("POST", "/methodist/loyalty/promos", { id: p.id, active: !p.active }), "Акция обновлена") })]))]];
  },

  async load() {
    const d = await api("GET", "/methodist/load");
    const max = Math.max(1, ...d.teachers.flatMap((t) => t.cells));
    const lvl = (v) => v === 0 ? 0 : Math.min(4, Math.ceil(v / max * 4));
    const others = (id) => d.teachers.filter((t) => t.id !== id);
    return ["Нагрузка преподавателей", "Тепловая карта уроков по неделям и перераспределение уроков", [
      h("section", { class: "card" }, h("div", { class: "table-wrap" }, h("table", { class: "heat" },
        h("thead", {}, h("tr", {}, h("th", {}, "Преподаватель"), d.weeks.map((w) => h("th", { class: "num" }, fmtDay(w).slice(0, 5))), h("th", { class: "num" }, "Итого"))),
        h("tbody", {}, d.teachers.map((t) => h("tr", {}, h("td", {}, t.name), t.cells.map((v, i) => h("td", { class: "cell h" + lvl(v), title: `${t.name}: ${v} ур. на неделе с ${fmtDay(d.weeks[i])}` }, v || "")),
          h("td", { class: "num" }, h("b", {}, t.cells.reduce((a, b) => a + b, 0)))))))),
        h("div", { class: "row small muted heat" }, "Меньше", [0, 1, 2, 3, 4].map((i) => h("span", { class: "heat-sw h" + i })), "больше")),
      h("div", { class: "grid g2" }, d.teachers.map((t) => h("section", { class: "card" }, h("h3", {}, t.name, " ", h("span", { class: "badge muted" }, plural((t.upcoming || []).length, "урок", "урока", "уроков") + " впереди")),
        (t.upcoming || []).length ? h("div", { class: "list" }, t.upcoming.slice(0, 6).map((l) => h("div", { class: "item" },
          h("div", { class: "meta" }, h("div", { class: "t" }, l.title), h("div", { class: "s" }, l.course_title + " · " + fmtWhen(l.scheduled_at))),
          sel("teacher", [["", "Передать…"], ...others(t.id).map((o) => [o.id, o.name])], "", { "aria-label": "Передать урок", class: "compact",
            onchange: (e) => e.target.value && act(null, () => api("POST", `/methodist/load/lessons/${l.id}`, { teacher_id: Number(e.target.value) }), "Урок передан другому преподавателю") }))))
          : empty("Нет предстоящих уроков", "calendar"))))]];
  },

  async archive() {
    const d = await api("GET", "/methodist/constructor");
    const rows = [];
    d.plans.forEach((p) => p.courses.forEach((c) => { if (c.status === "archived" || p.archived_at) rows.push({ ...c, plan: p.title }); }));
    return ["Архив курсов", "Только просмотр: завершённые и снятые с витрины курсы", [
      h("p", { class: "muted small" }, icon("lock"), " Архивные курсы не редактируются; вернуть курс можно, изменив статус в карточке через конструктор."),
      card(null, table([{ key: "title", label: "Курс" }, { key: "plan", label: "Учебный план" }, { key: "discipline", label: "Направление" }, { key: "age_group", label: "Возраст", fmt: (v) => ageBadge(v) },
        { key: "students_count", label: "Учеников", num: true }, { key: "lessons_count", label: "Уроков", num: true }, { key: "price", label: "Цена", num: true, fmt: fmtMoney }], rows,
      (c) => btn("Просмотр", { href: "#/course/" + c.course_id, cls: "small ghost", icon: "eye" })))]];
  },
});
function promoForm(p) {
  return formDialog(p ? "Акция" : "Новая акция", [{ name: "title", label: "Название", required: true, value: p?.title },
    { name: "multiplier", label: "Множитель баллов", type: "number", min: 1, max: 5, step: 0.1, value: p?.multiplier ?? 1.5 },
    { name: "starts_on", label: "Начало", type: "date", required: true, value: p?.starts_on || isoToday() },
    { name: "ends_on", label: "Окончание", type: "date", required: true, value: p?.ends_on || new Date(Date.now() + 30 * 864e5).toISOString().slice(0, 10) },
    { name: "active", label: "Активна", type: "switch", value: p ? p.active : true }],
  "Сохранить", (data) => api("POST", "/methodist/loyalty/promos", { ...(p ? { id: p.id } : {}), ...data }), { ok: "Акция сохранена" });
}

// КОР: у ученика — прохождение (roles.js), у методиста — критерии, вопросы и допуск
const studentKor = VIEWS.kor;
VIEWS.kor = async (param) => {
  if (state.role !== "methodist") return studentKor(param);
  let cid = param;
  if (!cid) {
    const dash = await api("GET", "/methodist/dashboard");
    cid = (dash.active.find((c) => c.has_kor) || dash.active[0] || {}).course_id;
    if (!cid) return ["Итоговый тест", "", card(null, empty("Нет активных курсов", "target"))];
  }
  const d = await api("GET", "/methodist/kor/" + cid);
  const k = d.kor || { title: "Итоговый контроль: " + (d.course?.title || ""), criteria_json: [], questions_json: [], pass_score: 60, min_avg: 60, max_attempts: 3 };
  const questions = (k.questions_json || []).map((q) => ({ q: q.q, options: [...q.options], answer: q.answer }));
  const qBox = h("div", { class: "stack" });
  function drawQ() {
    qBox.replaceChildren(...questions.map((q, i) => h("div", { class: "card question" },
      h("div", { class: "row between" }, h("b", {}, "Вопрос " + (i + 1)), iconBtn("trash", "Удалить вопрос", () => { questions.splice(i, 1); drawQ(); })),
      h("label", {}, "Текст", h("input", { value: q.q, oninput: (e) => { q.q = e.target.value; } })),
      h("label", {}, "Варианты — по одному в строке", h("textarea", { oninput: (e) => { q.options = e.target.value.split("\n").map((s) => s.trim()).filter(Boolean); } }, q.options.join("\n"))),
      h("label", {}, "Номер правильного варианта (с 1)", h("input", { type: "number", min: 1, value: (q.answer ?? 0) + 1, oninput: (e) => { q.answer = Number(e.target.value) - 1; } })))));
  }
  drawQ();
  const form = h("form", { class: "form", onsubmit: (e) => {
    e.preventDefault();
    const f = formData(e.target);
    act(e.target.querySelector("button[type=submit]"), () => api("PUT", "/methodist/kor/" + cid, { title: f.title, pass_score: Number(f.pass_score), min_avg: Number(f.min_avg), max_attempts: Number(f.max_attempts),
      criteria: (f.criteria || "").split("\n").map((s) => s.trim()).filter(Boolean), questions }), "Итоговый тест сохранён");
  } },
    h("label", {}, "Название", h("input", { name: "title", required: true, value: k.title })),
    h("div", { class: "grid g3" }, h("label", {}, "Проходной балл теста, %", h("input", { name: "pass_score", type: "number", min: 1, max: 100, value: k.pass_score })),
      h("label", {}, "Мин. средний за ДЗ для допуска", h("input", { name: "min_avg", type: "number", min: 0, max: 100, value: k.min_avg })),
      h("label", {}, "Попыток", h("input", { name: "max_attempts", type: "number", min: 1, max: 10, value: k.max_attempts }))),
    h("label", {}, "Критерии оценивания — по одному в строке", h("textarea", { name: "criteria", rows: 4 }, (k.criteria_json || []).map((c) => typeof c === "string" ? c : c.title).join("\n"))),
    h("h3", {}, "Вопросы теста"), qBox,
    h("div", { class: "row" }, btn("Добавить вопрос", { icon: "plus", onclick: () => { questions.push({ q: "", options: ["", ""], answer: 0 }); drawQ(); } }),
      h("button", { class: "btn primary", type: "submit" }, icon("check"), "Сохранить итоговый тест")));
  const groups = [...new Set(d.students.map((s) => s.group_name).filter(Boolean))];
  return ["Итоговый тест · " + (d.course?.title || ""), "Вопросы, критерии допуска и открытие итогового теста для ученика или группы", [
    h("div", { class: "card" }, h("label", {}, "Курс", sel("course", d.courses.map((c) => [c.id, c.title + (c.status === "published" ? "" : " (" + ((STATUS[c.status] || [c.status])[0]) + ")")]), cid,
      { onchange: (e) => { location.hash = "#/kor/" + e.target.value; } }))),
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, h("h2", {}, icon("edit"), "Вопросы итогового теста"), form),
      h("section", { class: "card" }, cardHead("Допуск учеников", ...groups.map((g) => btn("Открыть группе " + g, { cls: "small", onclick: (e) => act(e.currentTarget, () => api("POST", `/methodist/kor/${cid}/open`, { group_name: g }), "Итоговый тест открыт группе " + g) }))),
        table([{ key: "student", label: "Ученик" }, { key: "group_name", label: "Группа" }, { key: "avg_score", label: "Средний", num: true, fmt: fmtNum },
          { key: "kor", label: "Статус", fmt: (x) => !x ? "—" : x.passed ? h("span", { class: "badge ok" }, "сдан · " + fmtNum(x.best_score)) : x.opened ? h("span", { class: "badge neon" }, "открыт · попыток " + x.attempts)
            : x.admitted ? h("span", { class: "badge violet" }, "допущен") : h("span", { class: "badge muted" }, !x.all_submitted ? "не все ДЗ" : "низкий балл") }],
        d.students, (s) => s.kor && s.kor.admitted && !s.kor.opened ? btn("Открыть", { cls: "small primary", onclick: (e) => act(e.currentTarget, () => api("POST", `/methodist/kor/${cid}/open`, { enrollment_id: s.enrollment_id }), "Итоговый тест открыт ученику") }) : null)))]];
};

// ================================================================== администратор БД
async function adminDashboard() {
  const d = await api("GET", "/admin/overview");
  const lb = d.last_backup;
  const ageH = lb && lb.finished_at ? (Date.now() - new Date(lb.finished_at)) / 3600e3 : null;
  return ["Состояние базы данных", `PostgreSQL ${String(d.version || "").split(" ")[1] || ""} · запущен ${fmtDate(d.started_at)}`, [
    h("div", { class: "kpis" }, stat(d.db_size, "размер БД", "db"), stat(fmtNum(d.cache_hit) + "%", "попаданий в кэш", "zap"), stat(d.connections, "подключений", "activity"),
      stat(d.users.total, `пользователей · ${d.users.locked} заблок.`, "users"), stat(d.audit_24h, "событий аудита за сутки", "list")),
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, cardHead("Резервная копия", btn("Копии", { href: "#/backups", cls: "small", icon: "refresh" })),
        lb ? kv([["Файл", h("span", { class: "mono" }, lb.file_name)], ["Завершена", fmtDate(lb.finished_at)], ["Размер", lb.size_bytes ? fmtNum(lb.size_bytes / 1048576) + " МБ" : "—"],
          ["Статус", badge(lb.status)], ["Давность", ageH === null ? "—" : ageH > 26 ? h("span", { class: "badge crit" }, Math.round(ageH) + " ч — копия устарела") : h("span", { class: "badge ok" }, Math.round(ageH) + " ч")]])
          : h("div", {}, h("span", { class: "badge crit" }, "копий нет"), h("p", { class: "muted small" }, "Создайте первую копию в разделе «Копии и восстановление»."))),
      h("section", { class: "card" }, h("h2", {}, icon("activity"), "Показатели"),
        table([{ key: "metric", label: "Метрика" }, { key: "value", label: "Значение" }, { key: "status", label: "", fmt: (v) => badge(v, { ok: ["норма", "ok"], warn: ["внимание", "warn"], warning: ["внимание", "warn"], crit: ["критично", "crit"], critical: ["критично", "crit"] }) }], d.health || []))),
    h("div", { class: "grid g2" },
      h("section", { class: "card" }, cardHead("Медленные запросы", btn("Мониторинг", { href: "#/monitoring", cls: "small ghost" })),
        (d.slow || []).length ? table([{ key: "query", label: "Запрос", fmt: (v) => h("span", { class: "mono small" }, String(v).slice(0, 90)) }, { key: "calls", label: "Вызовов", num: true },
          { key: "mean_ms", label: "Средн., мс", num: true, fmt: fmtNum }], d.slow) : empty("pg_stat_statements не подключён или медленных запросов нет", "zap")),
      h("section", { class: "card" }, cardHead("Аудит — последние события", btn("Вся лента", { href: "#/audit", cls: "small ghost" })),
        h("div", { class: "list" }, (d.audit_recent || []).slice(0, 7).map((a) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("list")),
          h("div", { class: "meta" }, h("div", { class: "t mono" }, a.action), h("div", { class: "s" }, `${a.actor || "система"} · ${a.entity_type || ""} ${a.entity_id ?? ""} · ${fmtDate(a.changed_at)}`))))))),
    (d.security || []).length ? card("События безопасности за 24 часа", table([{ key: "action", label: "Событие", cls: "mono" }, { key: "events", label: "Количество", num: true }, { key: "last_at", label: "Последнее", fmt: fmtDate }], d.security)) : null,
    card("Крупнейшие таблицы", table([{ key: "name", label: "Таблица", cls: "mono" }, { key: "rows", label: "Строк", num: true, fmt: fmtNum }, { key: "size", label: "Размер", num: true }], d.tables || []))]];
}

Object.assign(VIEWS, {
  async rbac() {
    const d = await api("GET", "/admin/rbac");
    const cell = (role, perm) => d.cells.find((c) => c.role === role && c.perm === perm);
    return ["Матрица прав (RBAC)", "5 ролей × права · возрастные условия · каждое изменение пишется в аудит", [
      h("section", { class: "card" }, h("div", { class: "table-wrap" }, h("table", { class: "matrix" },
        h("thead", {}, h("tr", {}, h("th", {}, "Право"), d.roles.map((r) => h("th", {}, ROLE_TITLES[r] || r)))),
        h("tbody", {}, d.perms.map((p) => h("tr", {}, h("td", {}, h("b", {}, p.title), h("div", { class: "mono small muted" }, p.perm)),
          d.roles.map((r) => {
            const c = cell(r, p.perm);
            if (!c) return h("td", { class: "muted" }, "—");
            return h("td", { title: c.updated_by ? `Изменено: ${c.updated_by}, ${fmtDate(c.updated_at)}` : "" },
              h("label", { class: "switch" }, h("input", { type: "checkbox", checked: c.allowed, "aria-label": `${p.title} — ${ROLE_TITLES[r]}`,
                onchange: async (e) => {
                  const allowed = e.target.checked;
                  if (!await confirmDialog(allowed ? "Выдать право?" : "Отозвать право?", `${ROLE_TITLES[r]}: «${p.title}»`, { danger: !allowed, ok: allowed ? "Выдать" : "Отозвать" })) { e.target.checked = !allowed; return; }
                  act(null, () => api("PUT", "/admin/rbac", { role: r, perm: p.perm, allowed }), allowed ? "Право выдано" : "Право отозвано");
                } }), h("span", { class: "track" })),
              c.condition ? h("div", { class: "cond" }, c.condition) : null);
          }))))))),
      h("p", { class: "muted small" }, "Условия «до 18» / «18+» применяются на уровне функций СУБД: например, оплата учеником доступна только с 18 лет, просмотр прогресса совершеннолетнего родителем — только с согласия.")]];
  },

  async backups() {
    const [list, sched] = await Promise.all([api("GET", "/admin/backups").catch((e) => ({ error: e.message, items: [] })), apiList("/admin/backup-schedule")]);
    return ["Резервные копии", "Ручная копия, регламент и проверочное восстановление (через микросервис резервного копирования)", [
      h("div", { class: "row" }, btn("Создать копию сейчас", { cls: "primary", icon: "refresh", onclick: (e) => act(e.currentTarget, () => api("POST", "/admin/backups"), (r) => `Копия ${r.name} создана`) })),
      h("br"),
      list.error ? card(null, h("div", { class: "row" }, h("span", { class: "badge crit" }, "сервис недоступен"), h("span", { class: "muted" }, list.error))) : null,
      card("Копии", table([{ key: "name", label: "Файл", cls: "mono" }, { key: "size", label: "Размер", num: true, fmt: (v) => fmtNum(v / 1048576) + " МБ" }, { key: "modified_at", label: "Создана", fmt: fmtDate }],
        list.items || [], (b) => btn("Восстановить (проверка)", { cls: "small danger", icon: "refresh", onclick: async (e) => {
          const ok = await confirmDialog("Проверочное восстановление", `Копия ${b.name} будет развёрнута в отдельную проверочную БД. Рабочая база не изменится.`, { typed: b.name, danger: true, ok: "Восстановить" });
          if (ok) act(e.target, () => api("POST", `/admin/backups/${encodeURIComponent(b.name)}/restore-check`, { confirm: b.name }), (r) => {
            const rows = Array.isArray(r.rows) ? r.rows : [];
            const total = rows.reduce((s, x) => s + (Number(x.restored) || 0), 0);
            // сверка идёт с живой БД: данные, появившиеся после копии, — не ошибка восстановления
            const diff = rows.filter((x) => x.restored !== x.source).map((x) => x.table);
            if (!r.ok) return "Ошибка восстановления: " + r.error;
            const note = !diff.length ? ", всё совпадает"
              : diff.length === 1 && diff[0] === "audit_log" ? "; журнал аудита пополнился после создания копии"
              : `; отличаются от текущей БД (изменения после копии): ${diff.join(", ")}`;
            return `Восстановление проверено: ${plural(rows.length, "таблица", "таблицы", "таблиц")}, ${fmtNum(total)} строк` + note;
          });
        } }))),
      card("Регламент", table([{ key: "kind", label: "Операция" }, { key: "when", label: "Когда" }, { key: "keep", label: "Хранение" }], sched))]];
  },

  async darchive() {
    const d = await api("GET", "/admin/archive");
    const active = d.teachers.filter((t) => t.is_active);
    return ["Архив", "Архивные таблицы, политика хранения и архивирование преподавателей", [
      h("section", { class: "card" }, cardHead("Архивные таблицы", btn("Запустить политику хранения", { cls: "small primary", icon: "archive", onclick: async (e) => {
        if (await confirmDialog("Перенос в архив", "Старые записи (журналы, сеансы, уведомления) будут перенесены в архивные таблицы.", { ok: "Запустить" }))
          act(e.target, () => api("POST", "/admin/archive/run"), (r) => "Политика хранения выполнена" + (r && typeof r === "object" ? ": " + Object.entries(r).map(([k, v]) => `${k} ${v}`).join(", ") : ""));
      } })), table([{ key: "object_name", label: "Объект", cls: "mono" }, { key: "rows_count", label: "Строк", num: true, fmt: fmtNum }, { key: "last_archived", label: "Последний перенос", fmt: fmtDate }], d.summary)),
      card("Преподаватели", table([{ key: "full_name", label: "ФИО" }, { key: "email", label: "Email", cls: "mono" }, { key: "is_active", label: "Статус", fmt: (v) => v ? h("span", { class: "badge ok" }, "работает") : h("span", { class: "badge muted" }, "в архиве") },
        { key: "last_login_at", label: "Последний вход", fmt: fmtDate }], d.teachers,
      (t) => t.is_active ? btn("В архив", { cls: "small danger", icon: "archive", onclick: () => formDialog("Архивировать преподавателя: " + t.full_name, [
        { name: "reason", label: "Причина", required: true, maxlength: 300, placeholder: "Увольнение, длительный отпуск…" },
        { name: "replacement_id", label: "Передать будущие уроки", type: "select", options: [["", "— не передавать —"], ...active.filter((x) => x.id !== t.id).map((x) => [x.id, x.full_name])] }],
      "Архивировать", (data) => api("POST", "/admin/archive/teachers/" + t.id, { reason: data.reason, replacement_id: data.replacement_id ? Number(data.replacement_id) : undefined }),
      { danger: true, ok: (r) => "Преподаватель в архиве, передано уроков: " + r.transferred }) })
        : btn("Вернуть", { cls: "small", onclick: (e) => act(e.currentTarget, () => api("POST", `/admin/archive/teachers/${t.id}/restore`), "Преподаватель возвращён") })))]];
  },

  async audit() {
    const q = hashQuery();
    const f = { q: q.get("q") || "", action: q.get("action") || "", from: q.get("from") || "", to: q.get("to") || "", limit: q.get("limit") || "200" };
    const params = new URLSearchParams(Object.entries(f).filter(([, v]) => v));
    const d = await api("GET", "/admin/audit?" + params);
    const form = h("form", { class: "filters", onsubmit: (e) => { e.preventDefault(); const x = formData(e.target); location.hash = "#/audit?" + new URLSearchParams(x); } },
      h("label", {}, "Поиск", h("input", { name: "q", value: f.q, placeholder: "пользователь, объект, данные" })),
      h("label", {}, "Действие", sel("action", [["", "Все"], ...(d.actions || []).map((a) => [a, a])], f.action)),
      h("label", {}, "С", h("input", { type: "date", name: "from", value: f.from })), h("label", {}, "По", h("input", { type: "date", name: "to", value: f.to })),
      h("label", {}, "Строк", sel("limit", [["100", "100"], ["200", "200"], ["500", "500"], ["1000", "1000"]], f.limit)),
      h("button", { class: "btn primary" }, icon("search"), "Найти"),
      btn("Экспорт CSV", { icon: "download", onclick: async (e) => { e.currentTarget.disabled = true; try { await download("/admin/audit.csv?" + params, "audit.csv"); flash("Лента аудита выгружена"); } catch (err) { flash(err.message, "error"); } finally { e.currentTarget.disabled = false; } } }));
    return ["Журнал аудита", "Все изменения данных и действия пользователей · для оплат указан плательщик", [
      card(null, form),
      card(plural(d.items.length, "событие", "события", "событий"), table([{ key: "changed_at", label: "Время", fmt: fmtDate }, { key: "action", label: "Действие", cls: "mono" },
        { key: "entity_type", label: "Объект", fmt: (v, r) => `${v || ""} ${r.entity_id ?? ""}` }, { key: "actor", label: "Пользователь", fmt: (v, r) => v || h("span", { class: "muted" }, r.db_user || "система") },
        { key: "details", label: "Оплата", fmt: (v) => v && v.payer ? h("span", { class: "small" }, h("b", {}, v.payer), ` за ${v.student || "—"} · ${fmtMoney(v.amount)}`) : "—" },
        { key: "client", label: "Адрес", cls: "mono small" }], d.items))]];
  },

  async monitoring() {
    const d = await api("GET", "/admin/monitoring");
    const planBox = h("div");
    const explain = async (key, b) => {
      b.disabled = true;
      try {
        const r = await api("GET", "/admin/explain/" + key);
        planBox.replaceChildren(card("EXPLAIN ANALYZE · " + key, h("pre", { class: "plan" }, r.sql), h("pre", { class: "plan" }, Array.isArray(r.plan) ? r.plan.join("\n") : typeof r.plan === "string" ? r.plan : JSON.stringify(r.plan, null, 2))));
        planBox.scrollIntoView({ behavior: "smooth", block: "start" });
      } catch (e) { flash(e.message, "error"); } finally { b.disabled = false; }
    };
    return ["Мониторинг", "Медленные запросы, планы выполнения, таблицы и активные сеансы", [
      h("section", { class: "card" }, h("h2", {}, icon("zap"), "План выполнения типовых запросов"), h("div", { class: "row" }, d.explain_keys.map((k) => btn(k, { cls: "small", onclick: (e) => explain(k, e.currentTarget) })))),
      planBox,
      card("Медленные запросы (pg_stat_statements)", d.slow.length ? table([{ key: "query", label: "Запрос", fmt: (v) => h("span", { class: "mono small" }, String(v).slice(0, 140)) }, { key: "calls", label: "Вызовов", num: true, fmt: fmtNum },
        { key: "mean_ms", label: "Средн., мс", num: true, fmt: fmtNum }, { key: "max_ms", label: "Макс., мс", num: true, fmt: fmtNum }, { key: "cache_hit_pct", label: "Кэш, %", num: true, fmt: fmtNum }], d.slow)
        : empty("Расширение pg_stat_statements не загружено — статистика запросов недоступна", "zap")),
      card("Таблицы", table([{ key: "table_name", label: "Таблица", cls: "mono" }, { key: "live_rows", label: "Строк", num: true, fmt: fmtNum }, { key: "dead_rows", label: "Мёртвых", num: true, fmt: fmtNum },
        { key: "seq_scan", label: "Seq scan", num: true, fmt: fmtNum }, { key: "idx_scan", label: "Index scan", num: true, fmt: fmtNum }, { key: "total_size", label: "Размер", num: true }, { key: "last_autovacuum", label: "Autovacuum", fmt: fmtDate }], d.tables)),
      card("Активные сеансы", table([{ key: "pid", label: "PID", num: true }, { key: "usename", label: "Пользователь" }, { key: "client", label: "Адрес", cls: "mono" }, { key: "state", label: "Состояние" },
        { key: "seconds", label: "Сек.", num: true }, { key: "blocked_by", label: "Блокирует", fmt: (v) => v && v.length ? h("span", { class: "badge crit" }, String(v)) : "—" },
        { key: "query", label: "Запрос", fmt: (v) => h("span", { class: "mono small" }, v || "") }], d.sessions))]];
  },

  async users() {
    const q = hashQuery();
    const f = { q: q.get("q") || "", role: q.get("role") || "", status: q.get("status") || "" };
    const items = await apiList("/admin/users?" + new URLSearchParams(Object.entries(f).filter(([, v]) => v)));
    const form = h("form", { class: "filters", onsubmit: (e) => { e.preventDefault(); location.hash = "#/users?" + new URLSearchParams(formData(e.target)); } },
      h("label", {}, "Поиск", h("input", { name: "q", value: f.q, placeholder: "ФИО или email" })),
      h("label", {}, "Роль", sel("role", [["", "Все"], ...Object.entries(ROLE_TITLES)], f.role)),
      h("label", {}, "Статус", sel("status", [["", "Все"], ["active", "Активные"], ["blocked", "Отключённые"], ["locked", "Заблокированные"]], f.status)),
      h("button", { class: "btn primary" }, icon("search"), "Найти"));
    return ["Пользователи", "Персональные данные замаскированы (телефоны) · роли и блокировки", [card(null, form),
      card(plural(items.length, "пользователь", "пользователя", "пользователей"), table([{ key: "id", label: "ID", num: true }, { key: "full_name", label: "ФИО" }, { key: "email", label: "Email", cls: "mono" },
        { key: "phone_masked", label: "Телефон", cls: "mono" }, { key: "roles", label: "Роли", fmt: (v) => (v || []).map((r) => h("span", { class: "badge muted" }, ROLE_TITLES[r] || r)) },
        { key: "is_active", label: "Статус", fmt: (v, r) => !v ? h("span", { class: "badge muted" }, "отключён") : r.locked_until && new Date(r.locked_until) > Date.now() ? h("span", { class: "badge crit" }, "заблокирован до " + fmtTime(r.locked_until)) : h("span", { class: "badge ok" }, "активен") },
        { key: "failed_logins", label: "Неудачных входов", num: true }, { key: "last_login_at", label: "Последний вход", fmt: fmtDate }], items))]];
  },
});
