/* «Вектор» — экраны ученика и родителя.
   Возрастное правило: ученик до 18 лет записывается и оплачивает только через родителя (раздел оплаты скрыт),
   с 18 лет — самостоятельно; родитель совершеннолетнего видит прогресс только с его согласия. */
"use strict";

// ------------------------------------------------------------------ общие блоки
function lessonRow(l, opts = {}) {
  const viewed = l.viewed || Number(l.progress_pct) >= 90;
  return h("div", { class: "lesson" + (viewed ? " done" : "") },
    h("button", { class: "play", type: "button", "aria-label": "Смотреть урок «" + l.title + "»", onclick: () => openVideo(l.lesson_id, l.title) }, icon(viewed ? "check" : "play")),
    h("div", {}, h("b", {}, l.title),
      h("div", { class: "small muted" }, fmtWhen(l.scheduled_at) + " · " + (l.duration_min || 45) + " мин" + (l.teacher ? " · " + l.teacher : "")),
      Number(l.progress_pct) > 0 && !viewed ? bar(l.progress_pct) : null),
    h("div", { class: "row" }, viewed ? h("span", { class: "badge ok" }, "просмотрено") : Number(l.progress_pct) > 0 ? h("span", { class: "badge neon" }, Math.round(l.progress_pct) + "%") : null,
      opts.hw && l.hw ? badge(l.hw.status) : null,
      btn("Открыть урок", { href: "#/lesson/" + l.lesson_id, cls: "small primary", icon: "book" })));
}
function receiptDialog(inv) {
  modal("Чек " + (inv.receipt_no || ""), h("div", { class: "receipt" },
    h("div", { class: "row between" }, h("span", { class: "service-tag" }, icon("card"), "VectorPay · электронный чек"), badge(inv.status, INVOICE_STATUS)),
    h("br"),
    h("div", { class: "line" }, h("span", {}, "Счёт"), h("b", { class: "mono" }, inv.invoice_no)),
    h("div", { class: "line" }, h("span", {}, "Курс"), h("b", {}, inv.course_title)),
    h("div", { class: "line" }, h("span", {}, "Ученик"), h("b", {}, inv.student)),
    h("div", { class: "line" }, h("span", {}, "Плательщик"), h("b", {}, inv.payer)),
    h("div", { class: "line" }, h("span", {}, "Оплачен"), h("b", {}, fmtDate(inv.paid_at))),
    h("div", { class: "line" }, h("span", {}, "Транзакция шлюза"), h("b", { class: "mono" }, inv.gateway_tx || "—")),
    h("div", { class: "line" }, h("span", {}, "Итого"), h("b", { class: "grad" }, fmtMoney(inv.amount))),
    h("br"), btn("Печать", { cls: "small ghost", icon: "file", onclick: () => window.print() })), { cls: "wide" });
}
function invoicesTable(items) {
  return table([
    { key: "invoice_no", label: "Счёт", cls: "mono" }, { key: "course_title", label: "Курс" }, { key: "student", label: "Ученик" },
    { key: "amount", label: "Сумма", num: true, fmt: fmtMoney }, { key: "status", label: "Статус", fmt: (v) => badge(v, INVOICE_STATUS) },
    { key: "created_at", label: "Выставлен", fmt: fmtDay }, { key: "paid_at", label: "Оплачен", fmt: fmtDate }],
  items, (i) => i.status === "issued" ? [btn("Оплатить", { cls: "small primary", icon: "card", onclick: () => openPay(i.id) }),
    btn("Отменить", { cls: "small ghost", onclick: async (e) => {
      if (await confirmDialog("Отменить счёт?", `Счёт ${i.invoice_no} на ${fmtMoney(i.amount)} будет аннулирован, заявка — закрыта.`, { danger: true, ok: "Отменить счёт" }))
        act(e.target, () => api("POST", `/invoices/${i.id}/cancel`), "Счёт отменён");
    } })]
    : i.status === "paid" ? btn("Чек", { cls: "small", icon: "file", onclick: () => receiptDialog(i) }) : null);
}
function requestsTable(items, opts = {}) {
  return table([
    { key: "course_title", label: "Курс" }, opts.parent ? { key: "student", label: "Ученик", fmt: (v, r) => h("span", {}, v, " ", h("span", { class: "muted small" }, r.student_age ? "(" + r.student_age + ")" : "")) }
      : { key: "parent", label: "Родитель", fmt: (v, r) => v || (r.status === "pending" ? h("a", { href: "#/invite" }, "пригласить") : "—") },
    { key: "price", label: "Стоимость", num: true, fmt: fmtMoney }, { key: "status", label: "Статус", fmt: (v, r) => requestBadge(r) },
    { key: "created_at", label: "Создана", fmt: fmtDate },
    { key: "student_comment", label: "Комментарии", fmt: (v, r) => h("div", { class: "small" }, v ? h("div", {}, "Ученик: ", v) : null, r.parent_comment ? h("div", { class: "muted" }, "Родитель: ", r.parent_comment) : null, !v && !r.parent_comment ? "—" : null) }],
  items, opts.actions);
}
function homeworkBox(lesson, hw, after) {
  const box = h("div", { class: "hw-box" });
  box.append(h("div", { class: "row between" }, h("b", {}, icon("edit"), " Домашнее задание"), hw && hw.deadline_at ? h("span", { class: "small muted" }, "срок: " + fmtDate(hw.deadline_at)) : null));
  if (lesson.homework_task || hw?.task) box.append(h("p", {}, lesson.homework_task || hw.task));
  if (!hw) { box.append(h("p", { class: "muted small" }, "Задание ещё не выдано преподавателем.")); return box; }
  box.append(chain(hw.status));
  if (hw.answer_text || hw.attachment_name) box.append(h("div", { class: "quote" }, h("div", { class: "small muted" }, "Ваш ответ · " + fmtDate(hw.submitted_at)), hw.answer_text || "",
    hw.attachment_name ? h("div", { class: "small" }, icon("file"), " ", hw.attachment_name) : null));
  if (hw.feedback) box.append(h("div", { class: "quote violet" }, h("div", { class: "small muted" }, "Комментарий преподавателя" + (hw.reviewed_at ? " · " + fmtDate(hw.reviewed_at) : "")), hw.feedback));
  if (hw.status === "graded") box.append(h("div", { class: "row" }, h("span", { class: "badge ok" }, "Оценка: " + fmtNum(hw.score))));
  if (lesson.review_text || hw.review_text) box.append(h("div", { class: "quote" }, h("div", { class: "small muted" }, icon("review"), " Разбор задания"), lesson.review_text || hw.review_text));
  if (["pending", "returned"].includes(hw.status)) {
    const text = h("textarea", { name: "text", placeholder: "Ответ, ссылка на репозиторий или пояснения…", maxlength: 8000 });
    const file = h("input", { type: "file", name: "file" });
    box.append(h("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault();
      const attachment = file.files[0] ? file.files[0].name : undefined;
      if (!text.value.trim() && !attachment) { flash("Добавьте текст ответа или файл", "error"); return; }
      const b = e.target.querySelector("button");
      b.disabled = true;
      try {
        await api("POST", `/student/lessons/${lesson.lesson_id}/answer`, { text: text.value.trim() || undefined, attachment });
        flash(hw.status === "returned" ? "Исправленная работа отправлена" : "Работа отправлена на проверку");
        if (after) after(); else render();
      } catch (err) { flash(err.message, "error"); b.disabled = false; }
    } }, h("label", {}, hw.status === "returned" ? "Исправленный ответ" : "Ответ", text),
      h("label", {}, "Файл (передаётся имя файла — учебный стенд)", file),
      h("div", {}, h("button", { class: "btn primary", type: "submit" }, icon("send"), hw.status === "returned" ? "Отправить повторно" : "Отправить"))));
  }
  return box;
}
function korPanel(c, link) {
  const k = c.kor || {};
  if (!k.exists) return h("p", { class: "muted small" }, "Итоговый контроль для курса не предусмотрен.");
  const reasons = [];
  if (!k.all_submitted) reasons.push("сданы не все домашние задания");
  if (!k.avg_ok) reasons.push(`средний балл ниже ${fmtNum(k.min_avg)}`);
  if (!k.opened) reasons.push("итоговый тест ещё не открыт для вашей группы (открывается в конце курса)");
  return h("div", { class: "stack" },
    h("div", { class: "row" }, h("b", {}, k.title || "Итоговый тест"),
      k.passed ? h("span", { class: "badge ok" }, "сдан · " + fmtNum(k.best_score)) : k.admitted ? h("span", { class: "badge neon" }, "допуск получен") : h("span", { class: "badge muted" }, "нет допуска")),
    k.description ? h("div", { class: "small" }, k.description) : null,
    h("div", { class: "small muted" }, `${k.questions ? plural(k.questions, "вопрос", "вопроса", "вопросов") + " · " : ""}${k.time_limit_min ? k.time_limit_min + " мин · " : ""}зачёт от ${fmtNum(k.pass_score)} баллов · ` +
      `попыток ${k.attempts || 0}, пересдача без ограничений` + (k.best_score !== null && k.best_score !== undefined ? ` · лучший результат ${fmtNum(k.best_score)}` : "")),
    c.quizzes_total ? h("div", { class: "small muted" }, `Тесты после теории: пройдено ${c.quizzes_passed || 0} из ${c.quizzes_total}`) : null,
    !k.admitted && !k.passed && reasons.length ? h("div", { class: "small" }, "Для допуска: " + reasons.join(", ")) : null,
    c.certificate_no ? h("div", { class: "row" }, h("span", { class: "badge violet" }, icon("award"), "Сертификат " + c.certificate_no),
      btn("Посмотреть и скачать", { cls: "small", icon: "download", onclick: () => showCertificate({ certificate_no: c.certificate_no }) })) : null,
    !k.passed && !c.certificate_no ? h("div", { class: "small muted" }, "Сертификат станет доступен сразу после сдачи итогового теста.") : null,
    link && k.admitted && !k.passed ? btn(k.attempts ? "Пересдать итоговый тест" : "Пройти итоговый тест", { href: "#/kor/" + c.enrollment_id, cls: "primary small", icon: "target" }) : null);
}

// ------------------------------------------------------------------ ученик
Object.assign(VIEWS, {
  async dashboard() {
    if (state.role === "parent") return parentDashboard();
    if (state.role !== "student") return staffDashboard();
    const d = await api("GET", "/student/dashboard");
    setCounter("homework", d.hw_todo || 0);
    const l = d.loyalty || {};
    const next = d.next_lesson;
    const content = [
      h("div", { class: "kpis" },
        stat(d.courses.length, "активных курсов", "book"),
        stat(d.hw_todo || 0, "заданий к сдаче", "edit"),
        stat(fmtNum(l.points || 0), "баллов · уровень «" + (l.level || "—") + "»", "star"),
        stat(d.is_minor ? d.age + " лет" : "18+", d.is_minor ? "оплата через родителя" : "оплата самостоятельно", d.is_minor ? "users" : "card")),
      h("div", { class: "grid g2" },
        h("section", { class: "card hover" }, h("h2", {}, icon("play"), "Следующий урок"),
          next ? h("div", { class: "stack" }, h("h3", {}, next.title), h("div", { class: "muted" }, next.course_title + " · " + (next.teacher || "")),
            h("div", { class: "row" }, icon("clock"), fmtWhen(next.scheduled_at), "·", (next.duration_min || 45) + " мин"),
            h("div", { class: "row" }, btn("Открыть урок", { href: "#/lesson/" + next.lesson_id, cls: "primary", icon: "book" }),
              btn("Видео", { icon: "play", onclick: () => openVideo(next.lesson_id, next.title) })))
            : empty("Ближайших уроков нет", "calendar")),
        h("section", { class: "card" }, h("h2", {}, icon("gift"), "Лояльность"),
          h("div", { class: "row" }, ring(l.ceil ? ((l.points - (l.floor || 0)) / ((l.ceil - (l.floor || 0)) || 1)) * 100 : 100, fmtNum(l.points || 0)),
            h("div", { class: "stack" }, h("b", {}, "Уровень «" + (l.level || "—") + "»"),
              l.next ? h("span", { class: "muted small" }, `до уровня «${l.next}» — ${plural(l.to_next, "балл", "балла", "баллов")}`) : h("span", { class: "muted small" }, "максимальный уровень"),
              btn("Награды", { href: "#/rewards", cls: "small ghost" }))))),
      h("section", { class: "card" }, cardHead("Мои курсы", btn("Каталог", { href: "#/catalog", cls: "small ghost", icon: "book" })),
        d.courses.length ? h("div", { class: "grid g2" }, d.courses.map((c) => h("a", { class: "card hover", href: "#/learn/" + c.course_id },
          h("div", { class: "row between" }, h("b", {}, c.title), badge(c.status)),
          h("div", { class: "small muted" }, c.discipline + (c.group_name ? " · группа " + c.group_name : "")),
          h("br"), h("div", { class: "row between small" }, h("span", {}, `Уроки ${c.lessons_viewed}/${c.lessons_total} · ДЗ ${c.hw_submitted}/${c.hw_total}`), h("b", {}, (c.progress ?? 0) + "%")), bar(c.progress),
          h("div", { class: "row small" }, h("span", { class: "muted" }, "Средний балл:"), h("b", {}, fmtNum(c.avg_score)), c.kor && c.kor.admitted && !c.kor.passed ? h("span", { class: "badge neon" }, "допуск к итоговому тесту") : null,
            c.certificate_no ? h("span", { class: "badge violet" }, "сертификат") : null))))
          : empty("Вы пока не записаны на курсы", "book")),
      h("div", { class: "grid g2" },
        card("Свежие оценки", d.fresh_grades.length ? h("div", { class: "list" }, d.fresh_grades.map((g) => h("a", { class: "item", href: "#/homework" },
          h("span", { class: "ico-box" }, h("b", {}, fmtNum(g.score))), h("div", { class: "meta" }, h("div", { class: "t" }, g.lesson_title), h("div", { class: "s" }, g.course_title + (g.feedback ? " · " + g.feedback : ""))))))
          : empty("Оценок пока нет", "star")),
        card(d.is_minor ? "Заявки родителю" : "Заявки и счета",
          d.unpaid.length && !d.is_minor ? h("div", { class: "list" }, d.unpaid.map((i) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("card")),
            h("div", { class: "meta" }, h("div", { class: "t" }, i.course_title), h("div", { class: "s mono" }, i.invoice_no)),
            btn("Оплатить " + fmtMoney(i.amount), { cls: "small primary", onclick: () => openPay(i.id) })))) : null,
          d.requests.length ? h("div", { class: "list" }, d.requests.slice(0, 4).map((r) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("inbox")),
            h("div", { class: "meta" }, h("div", { class: "t" }, r.course_title), h("div", { class: "s" }, (d.is_minor ? "Родитель: " + (r.parent || "ещё не привязан") + " · " : "") + fmtDate(r.created_at))), requestBadge(r))))
            : !d.unpaid.length ? empty("Заявок нет — выберите курс в каталоге", "inbox") : null))];
    return ["Дашборд", "Следующий урок, прогресс, баллы и свежие оценки", content];
  },

  async schedule() {
    const items = await apiList("/student/timetable");
    const now = Date.now();
    let mode = hashQuery().get("past") ? "past" : "next";
    const list = h("div", { class: "stack" });
    function draw() {
      const rows = items.filter((l) => mode === "past" ? new Date(l.scheduled_at) < now : new Date(l.scheduled_at) >= now - 3600e3);
      if (mode === "past") rows.reverse();
      const days = {};
      rows.forEach((l) => { (days[new Date(l.scheduled_at).toDateString()] ||= []).push(l); });
      list.replaceChildren(...(rows.length ? Object.values(days).slice(0, 30).map((ls) => h("section", { class: "card" },
        h("h3", {}, new Date(ls[0].scheduled_at).toLocaleDateString("ru-RU", { weekday: "long", day: "numeric", month: "long" })),
        h("div", { class: "list" }, ls.map((l) => h("div", { class: "item" },
          h("div", { class: "when" }, h("b", {}, fmtTime(l.scheduled_at)), h("small", {}, (l.duration_min || 45) + " мин")),
          h("div", { class: "meta" }, h("div", { class: "t" }, l.title), h("div", { class: "s" }, `${l.course_title} · ${l.module_title || ""} · ${l.teacher || ""}`)),
          h("div", { class: "row" }, l.viewed ? h("span", { class: "badge ok" }, "просмотрено") : null, l.hw_status ? badge(l.hw_status) : null, badge(l.status),
            btn("Открыть урок", { href: "#/lesson/" + l.lesson_id, cls: "small " + (l.viewed ? "ghost" : "primary"), icon: "book" }))))))) : [card(null, empty("Уроков нет", "calendar"))]));
    }
    const seg = h("div", { class: "chips" }, [["next", "Предстоящие"], ["past", "Прошедшие"]].map(([v, t]) => {
      const c = h("button", { class: "chip", type: "button", "aria-pressed": String(mode === v), onclick: () => {
        mode = v; seg.querySelectorAll(".chip").forEach((x) => x.setAttribute("aria-pressed", String(x === c))); draw();
      } }, t);
      return c;
    }));
    draw();
    return ["Расписание", "Уроки всех курсов: краткая теория, тест, запись занятия и лекция", seg, h("br"), list];
  },

  async courses() {
    const d = await api("GET", "/student/dashboard");
    if (d.courses.length === 1) { location.replace("#/learn/" + d.courses[0].course_id); return ["Мои уроки", "", []]; }
    return ["Мои уроки", "Выберите курс — уроки с теорией, тестами, видео и лекциями", d.courses.length ? h("div", { class: "grid g2" }, d.courses.map((c) => h("a", { class: "course-big glass card hover", href: "#/learn/" + c.course_id },
      h("div", { class: "img" }, h("img", { src: dirImage(c.discipline), alt: "" })),
      h("div", { class: "body" }, h("span", { class: "badge muted" }, c.discipline), h("h3", {}, c.title),
        h("div", { class: "small muted" }, `Просмотрено ${c.lessons_viewed} из ${c.lessons_total}`), bar(c.lessons_total ? c.lessons_viewed / c.lessons_total * 100 : 0),
        h("span", { class: "small" }, "Открыть уроки →")))))
      : card(null, empty("Вы пока не записаны на курсы", "video"), btn("Каталог курсов", { href: "#/catalog", cls: "primary" }))];
  },

  async learn(cid) {
    const c = await api("GET", "/student/courses/" + cid);
    const modules = c.modules.map((m, i) => {
      const lessons = m.lessons || [];
      const done = lessons.filter((l) => l.viewed).length;
      const open = lessons.some((l) => !l.viewed) && !c.modules.slice(0, i).some((pm) => (pm.lessons || []).some((l) => !l.viewed));
      return h("details", { class: "module", open: open || (i === 0 && !c.modules.some((pm) => (pm.lessons || []).some((l) => !l.viewed))) },
        h("summary", {}, h("span", { class: "num-pill" }, String(i + 1).padStart(2, "0")),
          h("div", {}, h("b", {}, m.title), h("div", { class: "small muted" }, `${done} из ${lessons.length} просмотрено`)), icon("chev", "chev")),
        h("div", { class: "mbody" }, m.goals ? h("p", { class: "muted small" }, "Цели: " + m.goals) : null,
          lessons.map((l) => h("div", { class: "stack" }, lessonRow(l, { hw: true }),
            l.hw || l.homework_task ? homeworkBox(l, l.hw ? { ...l.hw, review_text: l.review_text } : null) : null,
            l.teacher_id ? h("div", { class: "row small" }, h("a", { href: "#/chatwith/" + l.teacher_id }, icon("chat"), " Написать преподавателю")) : null))));
    });
    return [c.title, c.discipline + (c.group_name ? " · группа " + c.group_name : "") + " · у каждого урока: краткая теория → лёгкий тест → видео → лекция → задание", [
      h("div", { class: "kpis" }, stat((c.progress ?? 0) + "%", "прогресс курса", "trend"), stat(`${c.lessons_viewed}/${c.lessons_total}`, "уроков просмотрено", "video"),
        stat(`${c.hw_submitted}/${c.hw_total}`, "заданий сдано", "edit"), stat(fmtNum(c.avg_score), "средний балл", "target")),
      h("div", { class: "grid g3" },
        h("section", { class: "card span2" }, h("h2", {}, icon("layers"), "Модули и уроки"), modules.length ? modules : empty("Уроки ещё не опубликованы")),
        h("div", { class: "stack" },
          h("section", { class: "card" }, h("h2", {}, icon("target"), "Итоговый тест и сертификат"), korPanel(c, true), h("br"), btn("Журнал оценок", { href: "#/grades", cls: "small ghost" })),
          h("section", { class: "card" }, h("h2", {}, icon("book"), "Дополнительно"), h("p", { class: "small muted" }, "Статьи, видеоразборы и лекции по вашему направлению."),
            btn("Материалы направления", { href: "#/library?d=" + encodeURIComponent(c.discipline || ""), icon: "book" }))))]];
  },

  async homework() {
    const items = await apiList("/student/works");
    const groups = [["todo", "К сдаче", (w) => ["pending", "returned"].includes(w.status)], ["sent", "На проверке", (w) => ["submitted", "late", "reviewing"].includes(w.status)],
      ["graded", "Оценено", (w) => w.status === "graded"], ["all", "Все", () => true]];
    setCounter("homework", items.filter(groups[0][2]).length);
    const render1 = (w) => h("section", { class: "card" },
      h("div", { class: "row between" }, h("div", {}, h("b", {}, w.lesson_title), h("div", { class: "small muted" }, `${w.course_title} · ${w.module_title || ""} · ${w.teacher || ""}`)),
        h("div", { class: "row" }, w.status === "graded" ? h("span", { class: "badge ok" }, "Оценка " + fmtNum(w.score)) : null, badge(w.status))),
      h("br"),
      homeworkBox({ lesson_id: w.lesson_id, homework_task: w.task, review_text: w.review_text }, w),
      w.teacher_id ? h("div", { class: "row small" }, h("a", { href: "#/chatwith/" + w.teacher_id }, icon("chat"), " Обсудить с преподавателем"),
        w.returned_count ? h("span", { class: "muted" }, "· возвратов: " + w.returned_count) : null) : null);
    return ["Домашние задания", "Отправлено → На проверке → Оценено / Возвращено · комментарии и разборы преподавателя",
      tabs("hw", groups.map(([id, label, f]) => {
        const list = items.filter(f);
        return [id, label, () => list.length ? h("div", { class: "stack" }, list.map(render1)) : card(null, empty("Заданий нет", "edit")), id !== "all" && list.length ? list.length : 0];
      }))];
  },

  async grades() {
    const d = await api("GET", "/student/grades");
    return ["Оценки и итоговый тест", "Журнал по модулям, средний балл, допуск к итоговому тесту и сертификат", gradesBlocks(d, true)];
  },

  async kor(enr) {
    const d = await api("GET", "/student/grades");
    const c = d.courses.find((x) => String(x.enrollment_id) === String(enr));
    if (!c) throw new Error("Зачисление не найдено");
    const area = h("div", { class: "stack" });
    const start = async (b) => {
      b.disabled = true;
      try {
        const t = await api("POST", `/student/kor/${enr}/start`);
        const answers = {};
        const submit = h("button", { class: "btn primary big", type: "button", onclick: async () => {
          if (Object.keys(answers).length < t.questions.length && !await confirmDialog("Есть вопросы без ответа", "Отправить ответы? Пропущенные вопросы будут засчитаны как неверные.")) return;
          submit.disabled = true;
          try {
            const r = await api("POST", `/student/kor/${enr}/submit`, { answers });
            area.replaceChildren(h("section", { class: "card result-big" },
              h("div", { class: "grad" }, fmtNum(r.score)), h("h2", {}, r.passed ? "Итоговый тест сдан!" : "Тест пока не сдан"),
              h("p", { class: "muted" }, `Верных ответов ${r.correct} из ${r.total} · зачёт от ${fmtNum(r.pass_score)}`),
              r.passed ? h("p", {}, r.certificate_no ? "Сертификат № " + r.certificate_no + " выдан. Он уже в профиле — его можно скачать в PDF или PNG." : (r.certificate_note || "Сертификат появится в профиле."))
                : h("p", { class: "muted" }, "Повторите темы с ошибками в лекциях и пересдайте — количество попыток не ограничено, засчитывается лучший результат."),
              h("div", { class: "row", style: { "justify-content": "center" } },
                r.passed && r.certificate_no ? btn("Посмотреть сертификат", { cls: "primary", icon: "award", onclick: () => showCertificate({ certificate_no: r.certificate_no }) }) : null,
                !r.passed ? btn("Пересдать сейчас", { cls: "primary", icon: "refresh", onclick: () => render() }) : null,
                btn("К оценкам", { href: "#/grades" }), btn("Профиль", { href: "#/profile" }))));
            flash(r.passed ? "Итоговый тест сдан — сертификат выдан" : "Попытка засчитана, можно пересдать", r.passed ? "ok" : "error");
          } catch (err) { flash(err.message, "error"); submit.disabled = false; }
        } }, icon("send"), "Завершить и отправить");
        area.replaceChildren(
          h("section", { class: "card" }, h("h2", {}, t.title), h("p", { class: "muted" }, `Зачёт от ${fmtNum(t.pass_score)} баллов${t.time_limit_min ? ", рекомендуемое время — " + t.time_limit_min + " минут" : ""}. Критерии:`),
            h("ul", {}, (t.criteria || []).map((k) => h("li", {}, typeof k === "string" ? k : (k.title || k.name || JSON.stringify(k)) + (k.weight ? ` — ${k.weight}%` : ""))))),
          ...t.questions.map((q, i) => h("section", { class: "card question" }, h("b", {}, `${i + 1}. ${q.q}`),
            h("div", { class: "opts" }, q.options.map((o, j) => h("label", { class: "opt" },
              h("input", { type: "radio", name: "q" + q.n, value: j, onchange: () => { answers[String(q.n)] = j; } }), h("span", {}, o)))))),
          h("div", {}, submit));
      } catch (err) { flash(err.message, "error"); b.disabled = false; }
    };
    area.append(h("section", { class: "card" }, h("h2", {}, icon("target"), c.kor.title || "Итоговый контроль"), korPanel(c, false), h("br"),
      c.kor.admitted && !c.kor.passed ? h("div", { class: "row" }, btn("Начать попытку", { cls: "primary", icon: "play", onclick: (e) => start(e.currentTarget) }),
        h("span", { class: "muted small" }, "Попытка засчитывается сразу после начала. Пересдавать можно без ограничений.")) : btn("К оценкам", { href: "#/grades" })));
    return ["Итоговый тест · " + c.title, "Проверка знаний по всему курсу — после сдачи сразу выдаётся сертификат", area];
  },

  async payments() {
    const [profile, requests, invoices] = await Promise.all([api("GET", "/profile"), apiList("/requests"), apiList("/invoices")]);
    if (profile.is_minor) {
      return ["Заявки на курсы", `Вам ${profile.age}: оплату производит родитель. Здесь — статус ваших заявок.`, [
        h("section", { class: "card" }, h("div", { class: "row" }, h("span", { class: "ico-box" }, icon("lock")),
          h("div", {}, h("b", {}, "Оплачивает родитель"), h("div", { class: "muted small" }, "Выберите курс в каталоге и нажмите «Записаться». Если родитель ещё не привязан — отправьте ему ссылку и код из раздела «Родитель»: он увидит заявку и оплатит."))),
          h("br"), h("div", { class: "row" }, btn("Каталог курсов", { href: "#/catalog", cls: "primary", icon: "book" }), btn("Код для родителя", { href: "#/invite", icon: "users" }))),
        card("Мои заявки", requestsTable(requests, { actions: (r) => r.status === "paid" ? btn("К обучению", { href: "#/learn/" + r.course_id, cls: "small" }) : null }))]];
    }
    const unpaid = invoices.filter((i) => i.status === "issued");
    const paid = invoices.filter((i) => i.status === "paid");
    return ["Оплаты и заявки", "Каталог → заявка → счёт → платёжный шлюз VectorPay → чек", [
      h("div", { class: "kpis" }, stat(unpaid.length, "счетов к оплате", "card"), stat(fmtMoney(unpaid.reduce((s, i) => s + Number(i.amount), 0)), "к оплате", "zap"),
        stat(fmtMoney(paid.reduce((s, i) => s + Number(i.amount), 0)), "оплачено всего", "check"), stat(paid.length, "чеков", "file")),
      unpaid.length ? h("section", { class: "card" }, h("h2", {}, icon("card"), "К оплате"), h("div", { class: "grid g2" }, unpaid.map((i) => h("div", { class: "card hover" },
        h("div", { class: "row between" }, h("span", { class: "mono small" }, i.invoice_no), badge(i.status, INVOICE_STATUS)), h("h3", {}, i.course_title),
        h("div", { class: "price" }, fmtMoney(i.amount)), h("br"),
        h("div", { class: "row" }, btn("Оплатить через VectorPay", { cls: "primary", icon: "card", onclick: () => openPay(i.id) })))))) : null,
      card("История оплат и чеки", invoicesTable(invoices.filter((i) => i.status !== "issued"))),
      card("Заявки", requestsTable(requests, { actions: (r) => r.status === "paid" ? btn("К обучению", { href: "#/learn/" + r.course_id, cls: "small" }) : null })),
      h("div", {}, btn("Записаться на новый курс", { href: "#/catalog", icon: "plus" }))]];
  },

  async rewards() {
    const r = await api("GET", "/student/rewards");
    const span = (r.ceil || r.points) - (r.floor || 0);
    return ["Лояльность", "Баллы за учёбу, уровни и значки", [
      h("div", { class: "grid g2" },
        h("section", { class: "card" }, h("div", { class: "row" }, ring(r.ceil ? (r.points - (r.floor || 0)) / (span || 1) * 100 : 100, fmtNum(r.points)),
          h("div", { class: "stack" }, h("h2", {}, "Уровень «" + r.level + "»"),
            r.next ? h("span", { class: "muted" }, `Следующий — «${r.next}» с ${fmtNum(r.ceil)} баллов`) : h("span", { class: "muted" }, "Максимальный уровень достигнут")))),
        h("section", { class: "card" }, h("h2", {}, icon("zap"), "Как заработать баллы"),
          h("div", { class: "list" }, (r.rules || []).map((x) => h("div", { class: "item" }, h("span", { class: "ico-box" }, icon("star")), h("div", { class: "meta" }, h("div", { class: "t" }, x.title)), h("b", { class: "grad" }, "+" + fmtNum(x.points))))),
          (r.promos || []).length ? h("div", { class: "row" }, r.promos.map((p) => h("span", { class: "badge violet" }, `${p.title} · ×${fmtNum(p.multiplier)} до ${fmtDay(p.ends_on)}`))) : null)),
      card("Значки", h("div", { class: "badges-grid" }, (r.badges || []).map((b) => h("div", { class: "medal" + (b.earned ? " on" : ""), title: b.hint },
        h("span", { class: "m" }, b.icon || "★"), h("b", {}, b.title), h("small", {}, b.hint))))),
      card("История начислений", table([{ key: "created_at", label: "Когда", fmt: fmtDate }, { key: "rule", label: "За что" }, { key: "points", label: "Баллы", num: true, fmt: (v) => (v > 0 ? "+" : "") + fmtNum(v) }], r.events || []))]];
  },
});

function gradesBlocks(d, own) {
  if (!d.courses.length) return [card(null, empty("Зачислений нет", "target"))];
  return [h("div", { class: "kpis" }, stat(fmtNum(d.avg_score), "средний балл", "target"), stat(d.courses.length, "курсов", "book"),
    stat(d.courses.filter((c) => c.kor && c.kor.passed).length, "итоговых тестов сдано", "check"), stat(d.courses.filter((c) => c.certificate_no).length, "сертификатов", "award")),
  ...d.courses.map((c) => h("section", { class: "card" },
    cardHead(c.title, h("span", { class: "muted small" }, "Средний балл"), h("b", {}, fmtNum(c.avg_score)), own ? btn("Уроки", { href: "#/learn/" + c.course_id, cls: "small ghost" }) : null),
    h("div", { class: "grid g3" },
      h("div", { class: "span2" }, (c.modules || []).map((m) => h("div", {}, h("div", { class: "row between" }, h("b", {}, m.title), h("span", { class: "badge " + (m.avg === null || m.avg === undefined ? "muted" : Number(m.avg) >= 80 ? "ok" : Number(m.avg) >= 60 ? "neon" : "warn") }, "ср. " + fmtNum(m.avg))),
        table([{ key: "lesson_title", label: "Урок" }, { key: "status", label: "Статус", fmt: (v) => badge(v) }, { key: "submitted_at", label: "Сдано", fmt: fmtDate },
          { key: "score", label: "Балл", num: true, fmt: fmtNum }], m.works || []), h("br")))),
      h("div", { class: "card" }, h("h3", {}, "Итоговый контроль"), korPanel(c, own))))),
  ];
}

// ------------------------------------------------------------------ родитель
async function parentDashboard() {
  const d = await api("GET", "/parent/dashboard");
  setCounter("requests", d.incoming.length);
  const kid = (k) => h("section", { class: "card hover" },
    h("div", { class: "row between" }, h("div", { class: "row" }, h("span", { class: "avatar" }, initials(k.name)), h("div", {}, h("h3", {}, k.name), h("div", { class: "small muted" }, (k.age ?? "?") + " лет"))),
      k.is_minor ? h("span", { class: "badge neon" }, "до 18 · оплачиваете вы") : h("span", { class: "badge violet" }, "Совершеннолетний, оплачивает сам")),
    h("br"),
    !k.confirmed ? h("p", { class: "muted" }, "Связь ожидает подтверждения.")
      : !k.can_view ? h("div", { class: "stack" }, h("div", { class: "row" }, icon("lock"), h("span", { class: "muted" }, "Просмотр прогресса закрыт: совершеннолетний ученик не дал согласия.")))
      : h("div", { class: "stack" },
        h("div", { class: "row small" }, h("span", { class: "muted" }, "Средний балл:"), h("b", {}, fmtNum(k.avg_score)), k.loyalty !== null && k.loyalty !== undefined ? h("span", { class: "badge muted" }, plural(k.loyalty, "балл", "балла", "баллов")) : null),
        k.courses.length ? k.courses.map((c) => h("div", {}, h("div", { class: "row between small" }, h("span", {}, c.title), h("b", {}, (c.progress ?? 0) + "%")), bar(c.progress))) : h("p", { class: "muted small" }, "Нет активных курсов"),
        k.next_lesson ? h("div", { class: "row small" }, icon("calendar"), "Ближайший урок: ", h("b", {}, k.next_lesson.title), fmtWhen(k.next_lesson.scheduled_at)) : null,
        h("div", { class: "row" }, btn("План и оценки", { href: "#/child/" + k.student_id, cls: "small primary", icon: "eye" }),
          k.is_minor ? btn("Записать на курс", { href: "#/enroll?student=" + k.student_id, cls: "small", icon: "plus" }) : null)));
  return ["Дашборд родителя", "Дети, прогресс, ближайшие занятия, счета и входящие заявки", [
    h("div", { class: "kpis" }, stat(d.children.length, "детей", "users"), stat(d.incoming.length, "заявок ждут решения", "inbox"),
      stat(d.unpaid.length, "неоплаченных счетов", "card"), stat(fmtMoney(d.unpaid.reduce((s, i) => s + Number(i.amount), 0)), "к оплате", "zap")),
    d.incoming.length ? h("section", { class: "card" }, h("h2", {}, icon("inbox"), "Входящие заявки"), h("div", { class: "list" }, d.incoming.map((r) => h("div", { class: "item" },
      h("span", { class: "ico-box" }, icon("send")), h("div", { class: "meta" }, h("div", { class: "t" }, `${r.student} просит записать на «${r.course_title}»`),
        h("div", { class: "s" }, fmtMoney(r.price) + " · " + fmtDate(r.created_at) + (r.student_comment ? " · «" + r.student_comment + "»" : ""))),
      h("div", { class: "row" }, btn("Подтвердить и оплатить", { cls: "small primary", onclick: (e) => decideRequest(r, true, e.currentTarget) }),
        btn("Отклонить", { cls: "small ghost", onclick: () => decideRequest(r, false) })))))) : null,
    d.unpaid.length ? card("Неоплаченные счета", invoicesTable(d.unpaid)) : null,
    d.children.length ? h("div", { class: "grid g2" }, d.children.map(kid)) : null,
    linkByCodeCard(!d.children.length)]];
}

// ------------------------------------------------------------------ привязка родителя по одноразовому коду
const inviteLink = () => location.origin + "/#/join";
async function copyText(text, okMsg) {
  try { await navigator.clipboard.writeText(text); flash(okMsg); return; } catch (e) { /* нет доступа к буферу — запасной способ */ }
  const ta = h("textarea", { readonly: true, class: "offscreen" }, text);
  document.body.append(ta); ta.select();
  let ok = false;
  try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
  ta.remove();
  flash(ok ? okMsg : "Скопируйте вручную: " + text, ok ? "ok" : "error");
}
function linkByCodeForm() {
  const input = h("input", { name: "code", required: true, maxlength: 20, placeholder: "K7QM-2XPA", autocomplete: "off", class: "mono" });
  return h("form", { class: "inline", onsubmit: async (e) => {
    e.preventDefault();
    const b = e.target.querySelector("button"); b.disabled = true;
    try {
      const r = await api("POST", "/parent/children/link", { code: input.value });
      flash(`Вы привязаны к ученику ${r.student}` + (r.requests ? ` · заявок к оплате: ${r.requests}` : ""));
      if (location.hash === "#/requests") render(); else location.hash = "#/requests";
    } catch (err) { flash(err.message, "error"); b.disabled = false; }
  } }, h("label", { class: "grow" }, "Код от ребёнка", input), h("button", { class: "btn primary" }, icon("link"), "Привязать"));
}
function linkByCodeCard(prominent) {
  return h("section", { class: "card" + (prominent ? " card-accent" : "") }, h("h2", {}, icon("link"), "Привязать ребёнка по коду"),
    h("p", { class: "muted small" }, "Код ребёнок видит в своём кабинете, в разделе «Родитель». После привязки вы увидите курсы, которые он выбрал, и сможете их оплатить."),
    linkByCodeForm());
}

VIEWS.invite = async () => {
  const d = await api("GET", "/student/parent-invite");
  const link = inviteLink();
  const parents = d.parents.filter((p) => p.confirmed);
  const message = "Привет! Я выбрал(а) курс в онлайн-школе «Вектор». Открой ссылку — код пришлю отдельным сообщением.";
  const codeCard = h("section", { class: "card invite-card" },
    h("span", { class: "kicker" }, "Код для родителя"),
    h("div", { class: "invite-code mono" }, d.code),
    h("div", { class: "muted small" }, "Одноразовый · действует до " + fmtDay(d.expires_at)),
    h("div", { class: "row" },
      btn("Скопировать код", { cls: "primary", icon: "copy", onclick: () => copyText(d.code, "Код скопирован") }),
      btn("Новый код", { cls: "ghost", icon: "refresh", onclick: async (e) => {
        const b = e.currentTarget;
        if (await confirmDialog("Выдать новый код?", "Текущий код перестанет работать. Уже привязанные родители останутся привязанными.", { ok: "Выдать новый" }))
          act(b, () => api("POST", "/student/parent-invite"), "Выдан новый код");
      } })),
    h("label", {}, "Ссылка для родителя", h("div", { class: "row nowrap" },
      h("input", { readonly: true, value: link, class: "grow mono", onfocus: (e) => e.target.select() }),
      btn("Копировать", { icon: "copy", onclick: () => copyText(link, "Ссылка скопирована") }))),
    navigator.share ? h("div", {}, btn("Отправить ссылку родителю", { icon: "share", onclick: () => navigator.share({ title: "Вектор — онлайн-школа", text: message, url: link }).catch(() => {}) })) : null,
    h("p", { class: "hint" }, "Отправьте ссылку и код разными сообщениями. Код работает один раз и только для аккаунта родителя."));
  const how = h("section", { class: "card" }, h("h2", {}, icon("list"), "Как это работает"),
    h("ol", { class: "steps-list" },
      h("li", {}, h("b", {}, "Выберите курс"), " в каталоге и нажмите «Записаться» — заявка сохранится."),
      h("li", {}, h("b", {}, "Отправьте родителю"), " ссылку и отдельно код."),
      h("li", {}, h("b", {}, "Родитель открывает ссылку"), ", создаёт аккаунт или входит и вводит код."),
      h("li", {}, h("b", {}, "Родитель видит заявку и оплачивает"), " — вы сразу зачислены на курс.")));
  return ["Родитель", d.is_minor ? `Вам ${d.age}: курс выбираете вы, оплачивает родитель` : "Вам 18+: родитель не обязателен, но его можно пригласить", [
    !d.is_minor ? h("section", { class: "card" }, h("div", { class: "row" }, h("span", { class: "ico-box" }, icon("info")),
      h("div", {}, h("b", {}, "Родитель вам не нужен"), h("div", { class: "muted small" }, "Вы записываетесь и оплачиваете сами. Пригласите родителя, только если хотите, чтобы он видел ваши успехи — доступ к прогрессу включается в профиле.")))) : null,
    h("div", { class: "grid g2" }, codeCard, how),
    d.waiting.length ? card("Ждут родителя", h("div", { class: "list" }, d.waiting.map((w) => h("a", { class: "item", href: "#/course/" + w.course_id },
      h("span", { class: "ico-box" }, icon("book")), h("div", { class: "meta" }, h("div", { class: "t" }, w.course_title), h("div", { class: "s" }, "заявка от " + fmtDate(w.created_at))),
      h("b", {}, fmtMoney(w.price))))))
      : d.is_minor ? card("Заявки", empty("Пока нет заявок — выберите курс в каталоге", "book"), btn("Каталог курсов", { href: "#/catalog", cls: "primary", icon: "book" })) : null,
    card("Привязанные родители", parents.length ? h("div", { class: "list" }, parents.map((p) => h("div", { class: "item" }, h("span", { class: "avatar" }, initials(p.name)),
      h("div", { class: "meta" }, h("div", { class: "t" }, p.name), h("div", { class: "s" }, "привязан")), h("span", { class: "badge ok" }, "подтверждено"))))
      : empty("Пока никто не привязан", "users"))]];
};
async function decideRequest(r, approve, b) {
  if (approve) {
    if (b) b.disabled = true;
    try {
      const res = await api("POST", `/parent/requests/${r.id}/decision`, { approve: true });
      flash("Заявка подтверждена — переходим к оплате");
      setTimeout(() => openPay(res.invoice_id), 500);
    } catch (err) { flash(err.message, "error"); if (b) b.disabled = false; }
    return;
  }
  formDialog("Отклонить заявку", [{ name: "comment", label: "Комментарий для ребёнка", type: "textarea", required: true, maxlength: 500, placeholder: "Например: давай выберем курс после каникул" }],
    "Отклонить", (data) => api("POST", `/parent/requests/${r.id}/decision`, { approve: false, comment: data.comment }), { danger: true, ok: "Заявка отклонена, ребёнок получит письмо" });
}

Object.assign(VIEWS, {
  async child(sid) {
    const plan = await api("GET", `/parent/children/${sid}/plan`);
    const reportForm = () => {
      const res = h("div");
      const today = isoToday();
      const from = new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10);
      const form = h("form", { class: "inline", onsubmit: async (e) => {
        e.preventDefault();
        const f = formData(e.target);
        const b = e.target.querySelector("button"); b.disabled = true;
        try {
          const r = await api("POST", `/parent/children/${sid}/report`, { from: f.from, to: f.to });
          res.replaceChildren(h("br"), kv([["Период", fmtDay(r.from) + " – " + fmtDay(r.to)], ["Просмотрено уроков", r.lessons_viewed], ["Сдано работ", r.works_submitted],
            ["Оценено работ", r.works_graded], ["Средний балл", fmtNum(r.avg_score)], ["Сдано с опозданием", r.late], ["Задолженности", r.debts]]),
            h("p", { class: "muted small" }, icon("mail"), " Отчёт отправлен на вашу почту — письмо в разделе «Почта»."));
          flash("Отчёт сформирован и отправлен на почту");
        } catch (err) { flash(err.message, "error"); } finally { b.disabled = false; }
      } }, h("label", {}, "С", h("input", { type: "date", name: "from", value: from, required: true })), h("label", {}, "По", h("input", { type: "date", name: "to", value: today, required: true })),
        h("button", { class: "btn primary" }, icon("mail"), "Сформировать и отправить"));
      return card("Отчёт за период", h("p", { class: "muted small" }, "Сводка по урокам и заданиям уходит письмом через почтовый сервис."), form, res);
    };
    const teachers = {};
    plan.courses.forEach((c) => (c.modules || []).forEach((m) => { if (m.teacher_id) teachers[m.teacher_id] = m.teacher; }));
    return [plan.student, `${plan.age} лет · ` + (plan.is_minor ? "до 18: запись и оплата через вас" : "совершеннолетний — просмотр с его согласия"), [
      tabs("child" + sid, [
        ["plan", "План обучения", () => plan.courses.length ? plan.courses.map((c) => h("section", { class: "card" },
          cardHead(c.title, badge(c.status), h("b", {}, (c.progress ?? 0) + "%")), bar(c.progress), h("br"),
          c.study_plan ? h("p", { class: "muted small" }, "Учебный план: " + c.study_plan) : null,
          h("div", { class: "grid g3" },
            h("div", { class: "span2" }, (c.modules || []).map((m) => h("div", { class: "item" }, h("span", { class: "num-pill" }, String(m.position).padStart(2, "0")),
              h("div", { class: "meta" }, h("div", { class: "t" }, m.title), h("div", { class: "s" }, (m.goals ? "Цели: " + m.goals + " · " : "") + plural(m.lessons || 0, "урок", "урока", "уроков") + " · " + (m.teacher || "—"))),
              m.teacher_id ? btn("Написать", { href: "#/chatwith/" + m.teacher_id, cls: "small ghost", icon: "chat" }) : null))),
            h("div", {}, h("h3", {}, "Динамика оценок"), (c.scores || []).length ? Charts.line({
              labels: c.scores.map((s) => fmtDay(s.at).slice(0, 5)), titles: c.scores.map((s) => s.lesson_title),
              series: [{ name: "Оценка", cls: "c1", values: c.scores.map((s) => s.score) }], max: 100 }) : empty("Оценок пока нет", "chart"),
              h("br"), korPanel(c, false))))) : card(null, empty("Нет курсов", "book"))],
        ["grades", "Оценки", async () => gradesBlocks(await api("GET", `/parent/children/${sid}/grades`), false)],
        ["works", "Задания", async () => {
          const items = await apiList(`/parent/children/${sid}/works`);
          return card(null, table([{ key: "lesson_title", label: "Урок" }, { key: "course_title", label: "Курс" }, { key: "status", label: "Статус", fmt: (v) => badge(v) },
            { key: "deadline_at", label: "Срок", fmt: fmtDate }, { key: "score", label: "Балл", num: true, fmt: fmtNum },
            { key: "feedback", label: "Комментарий", fmt: (v) => v ? h("span", { class: "small" }, v) : "—" }], items,
          (w) => w.teacher_id && ["graded", "returned"].includes(w.status) ? btn("Запросить разбор", { cls: "small ghost", icon: "review", onclick: () => formDialog("Запрос разбора задания",
            [{ name: "body", label: `Вопрос преподавателю (${w.teacher}) по «${w.lesson_title}»`, type: "textarea", required: true, value: "Здравствуйте! Разберите, пожалуйста, ошибки в этой работе." }],
            "Отправить", (data) => api("POST", "/chat/" + w.teacher_id, { body: data.body, kind: "review_request", lesson_id: w.lesson_id }), { ok: "Запрос отправлен преподавателю", after: () => {} }) }) : null));
        }],
        ["rewards", "Баллы", async () => {
          const r = await api("GET", `/parent/children/${sid}/rewards`);
          return [h("div", { class: "kpis" }, stat(fmtNum(r.points), "баллов", "star"), stat(r.level, "уровень", "award"), stat((r.badges || []).filter((b) => b.earned).length, "значков", "gift")),
            card("Значки", h("div", { class: "badges-grid" }, (r.badges || []).map((b) => h("div", { class: "medal" + (b.earned ? " on" : "") }, h("span", { class: "m" }, b.icon || "★"), h("b", {}, b.title)))))];
        }],
        ["certs", "Сертификаты", async () => {
          const items = await apiList(`/parent/children/${sid}/certificates`);
          return items.length ? h("div", { class: "grid g3" }, items.map(certCard)) : card(null, empty("Сертификатов пока нет", "award"));
        }],
        ["report", "Отчёт на почту", () => reportForm()],
        ["teachers", "Преподаватели", () => card("Чат с преподавателями", Object.keys(teachers).length ? h("div", { class: "list" }, Object.entries(teachers).map(([id, name]) => h("a", { class: "item clickable", href: "#/chatwith/" + id },
          h("span", { class: "avatar" }, initials(name)), h("div", { class: "meta" }, h("div", { class: "t" }, name), h("div", { class: "s" }, "Преподаватель")), icon("chat")))) : empty("Нет преподавателей", "users"))],
      ])]];
  },

  async requests() {
    const items = await apiList("/requests");
    const pending = items.filter((r) => r.status === "pending");
    setCounter("requests", pending.length);
    return ["Заявки детей", "Подтвердите и оплатите либо отклоните с комментарием", [
      pending.length ? h("div", { class: "grid g2" }, pending.map((r) => h("section", { class: "card hover" },
        h("div", { class: "row between" }, h("span", { class: "badge neon" }, r.student + (r.student_age ? ", " + r.student_age : "")), badge(r.status, REQUEST_STATUS)),
        h("h3", {}, r.course_title), h("div", { class: "price" }, fmtMoney(r.price)),
        r.student_comment ? h("div", { class: "quote" }, h("div", { class: "small muted" }, "Комментарий ребёнка"), r.student_comment) : null,
        h("div", { class: "small muted" }, "Создана " + fmtDate(r.created_at)), h("br"),
        h("div", { class: "row" }, btn("Подтвердить и оплатить", { cls: "primary", icon: "card", onclick: (e) => decideRequest(r, true, e.currentTarget) }),
          btn("Отклонить", { cls: "ghost", onclick: () => decideRequest(r, false) }))))) : card(null, empty("Новых заявок нет", "inbox")),
      linkByCodeCard(false),
      card("История заявок", requestsTable(items.filter((r) => r.status !== "pending"), { parent: true,
        actions: (r) => r.status === "approved" && r.invoice && r.invoice.status === "issued" ? btn("Оплатить", { cls: "small primary", onclick: () => openPay(r.invoice.id) }) : null }))]];
  },

  async enroll() {
    const [d, courses] = await Promise.all([api("GET", "/parent/dashboard"), apiList("/courses")]);
    const kids = d.children.filter((k) => k.confirmed && k.is_minor);
    const adults = d.children.filter((k) => k.confirmed && !k.is_minor);
    if (!kids.length) return ["Записать ребёнка", "", card(null, empty(adults.length ? "Ваши дети совершеннолетние — они записываются и оплачивают сами." : "Нет подтверждённых детей младше 18 лет.", "users")),
      linkByCodeCard(!adults.length)];
    const pre = hashQuery().get("student");
    let kid = kids.find((k) => String(k.student_id) === pre) || kids[0];
    const grid = h("div", { class: "grid g2" });
    const groupFor = (age) => age <= 10 ? "7-10" : age <= 14 ? "11-14" : "15-17";
    function draw() {
      const enrolled = new Set((kid.courses || []).map((c) => c.course_id));
      const list = courses.filter((c) => c.age_group !== "18+" && !enrolled.has(c.course_id))
        .sort((a, b) => (b.age_group === groupFor(kid.age)) - (a.age_group === groupFor(kid.age)));
      grid.replaceChildren(...list.map((c) => h("section", { class: "card hover" },
        h("div", { class: "row between" }, h("div", { class: "row" }, ageBadge(c.age_group), h("span", { class: "badge muted" }, c.discipline)),
          c.age_group === groupFor(kid.age) ? h("span", { class: "badge ok" }, "по возрасту") : null),
        h("h3", {}, c.title), h("p", { class: "muted small" }, (c.description || "").slice(0, 140)),
        h("div", { class: "row between" }, h("span", { class: "price" }, fmtMoney(c.price)),
          h("div", { class: "row" }, btn("Подробнее", { href: "#/course/" + c.course_id, cls: "small ghost" }),
            btn("Записать и оплатить", { cls: "small primary", icon: "card", onclick: async (e) => {
              e.currentTarget.disabled = true;
              try {
                const r = await api("POST", "/parent/requests", { student_id: kid.student_id, course_id: c.course_id });
                flash("Счёт выставлен — переходим в платёжный шлюз");
                setTimeout(() => openPay(r.invoice_id), 500);
              } catch (err) { flash(err.message, "error"); e.currentTarget.disabled = false; }
            } }))))));
      if (!list.length) grid.replaceChildren(card(null, empty("Подходящих курсов нет", "book")));
    }
    const chips = h("div", { class: "chips" }, kids.map((k) => {
      const c = h("button", { class: "chip", type: "button", "aria-pressed": String(k === kid), onclick: () => {
        kid = k; chips.querySelectorAll(".chip").forEach((x) => x.setAttribute("aria-pressed", String(x === c))); draw();
      } }, `${k.name} (${k.age})`);
      return c;
    }));
    draw();
    return ["Записать ребёнка", "Только для детей младше 18 лет: курс → счёт → оплата в VectorPay → зачисление", [
      card(null, h("div", { class: "hint" }, "Ребёнок"), h("br"), chips,
        adults.length ? h("p", { class: "muted small" }, adults.map((a) => a.name).join(", ") + " — совершеннолетние, записываются сами.") : null), grid]];
  },
});

// оплаты родителя используют тот же экран, что и у совершеннолетнего ученика, но с отдельным заголовком
const studentPayments = VIEWS.payments;
VIEWS.payments = async () => {
  if (state.role !== "parent") return studentPayments();
  const invoices = await apiList("/invoices");
  const unpaid = invoices.filter((i) => i.status === "issued");
  return ["Счета и оплаты", "Счёт → платёжный шлюз VectorPay → чек; оплата за детей младше 18 лет", [
    h("div", { class: "kpis" }, stat(unpaid.length, "к оплате", "card"), stat(fmtMoney(unpaid.reduce((s, i) => s + Number(i.amount), 0)), "сумма к оплате", "zap"),
      stat(fmtMoney(invoices.filter((i) => i.status === "paid").reduce((s, i) => s + Number(i.amount), 0)), "оплачено", "check")),
    unpaid.length ? card("К оплате", invoicesTable(unpaid)) : null,
    card("История и чеки", invoicesTable(invoices.filter((i) => i.status !== "issued")))]];
};
