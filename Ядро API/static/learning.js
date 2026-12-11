/* «Вектор» — направления, преподаватели и отзывы, профиль с фото, уроки (теория → тест → видео → лекция),
   библиотека направления и сертификаты (PDF/PNG). Подключается после app.js и roles.js. */
"use strict";

ICONS.pause = "M7 5h3v14H7zM14 5h3v14h-3z";
ICONS.camera = "M4 7h3l2-3h6l2 3h3v13H4zM12 17a4 4 0 1 0 0-8 4 4 0 0 0 0 8z";
ICONS.image = "M3 4h18v16H3zM3 16l5-5 4 4 3-3 6 6M15.5 8.5h.01";
const SCENE_ICONS = { rocket: "zap", code: "file", layout: "grid", people: "users", briefcase: "card", cert: "award", math: "target",
  chat: "chat", globe: "globe", bot: "zap", tool: "edit", chip: "layers", plane: "send", exam: "check", book: "book", play: "play" };
const iconOf = (name) => icon(SCENE_ICONS[name] || (ICONS[name] ? name : "book"));
const mmss = (s) => Math.floor(s / 60) + ":" + String(Math.floor(s % 60)).padStart(2, "0");

// ------------------------------------------------------------------ маленький Markdown → DOM (без innerHTML)
function mdInline(s) {
  const out = [];
  const re = /(`[^`]+`|\*\*[^*]+\*\*)/g;
  let last = 0, m;
  while ((m = re.exec(s))) {
    if (m.index > last) out.push(s.slice(last, m.index));
    out.push(m[0][0] === "`" ? h("code", {}, m[0].slice(1, -1)) : h("b", {}, m[0].slice(2, -2)));
    last = re.lastIndex;
  }
  if (last < s.length) out.push(s.slice(last));
  return out;
}
function md(text) {
  const root = h("div", { class: "md" });
  const lines = String(text || "").replace(/\r\n?/g, "\n").split("\n");
  let list = null, para = [];
  const flush = () => { if (para.length) { root.append(h("p", {}, mdInline(para.join(" ")))); para = []; } };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    let m;
    if (line.startsWith("```")) {
      flush(); list = null;
      const code = [];
      for (i++; i < lines.length && !lines[i].startsWith("```"); i++) code.push(lines[i]);
      root.append(h("pre", { class: "code" }, h("code", {}, code.join("\n"))));
    } else if ((m = line.match(/^(#{1,4})\s+(.*)/))) {
      flush(); list = null; root.append(h("h" + Math.min(5, m[1].length + 1), {}, mdInline(m[2])));
    } else if ((m = line.match(/^\s*[-*•]\s+(.*)/)) || (m = line.match(/^\s*(\d+)[.)]\s+(.*)/))) {
      flush();
      const ordered = m.length === 3;
      if (!list || list.tagName !== (ordered ? "OL" : "UL")) { list = h(ordered ? "ol" : "ul"); root.append(list); }
      list.append(h("li", {}, mdInline(ordered ? m[2] : m[1])));
    } else if ((m = line.match(/^>\s?(.*)/))) {
      flush(); list = null; root.append(h("blockquote", {}, mdInline(m[1])));
    } else if (!line.trim()) { flush(); list = null; } else { list = null; para.push(line.trim()); }
  }
  flush();
  return root;
}

// ------------------------------------------------------------------ люди: фото, рейтинг, карточка
function avatarEl(p, cls) {
  const src = p && (p.avatar || p.avatar_url);
  const c = "avatar" + (cls ? " " + cls : "");
  return src ? h("img", { class: c + " photo", src, alt: p.name ? "Фото: " + p.name : "", loading: "lazy" }) : h("span", { class: c }, initials(p && (p.name || p.full_name)));
}
function stars(rating, count) {
  const r = Number(rating) || 0;
  const full = Math.round(r);
  return h("span", { class: "stars", title: count !== undefined ? `Рейтинг ${fmtNum(r)} из 5 · ${plural(count, "отзыв", "отзыва", "отзывов")}` : `Оценка ${r} из 5`,
    "aria-label": `Рейтинг ${fmtNum(r)} из 5` },
    h("span", { class: "on" }, "★".repeat(full)), h("span", { class: "off" }, "★".repeat(5 - full)),
    rating !== null && rating !== undefined && count !== undefined ? h("b", {}, " " + fmtNum(r)) : null,
    count !== undefined ? h("small", {}, " · " + (count ? plural(count, "отзыв", "отзыва", "отзывов") : "отзывов пока нет")) : null);
}
function ratingTone(r) { return r === null || r === undefined ? "" : r >= 4.5 ? "good" : r >= 3.5 ? "mid" : "low"; }
function teacherCard(t) {
  return h("a", { class: "person-card", href: "#/person/" + t.id },
    avatarEl(t, "lg"),
    h("div", { class: "grow" }, h("b", {}, t.name), h("div", { class: "small muted" }, t.headline || "Преподаватель"),
      h("div", { class: "row small" }, stars(t.rating, t.reviews || 0)),
      h("div", { class: "small muted" }, [t.experience_years ? "стаж " + plural(t.experience_years, "год", "года", "лет") : null,
        (t.courses || []).length ? (typeof t.courses[0] === "string" ? t.courses.join(", ") : plural(t.courses.length, "курс", "курса", "курсов")) : null].filter(Boolean).join(" · "))),
    h("span", { class: "rating-pill " + ratingTone(t.rating) }, t.rating !== null && t.rating !== undefined ? fmtNum(t.rating) : "—"));
}
function reviewItem(r, opts = {}) {
  return h("article", { class: "review" + (r.hidden ? " hidden-review" : "") },
    h("div", { class: "row between" }, h("div", { class: "row" }, stars(r.rating), h("b", {}, r.student || "Ученик")),
      h("span", { class: "small muted" }, fmtDay(r.created_at))),
    h("div", { class: "small muted" }, (opts.teacher !== false && r.teacher ? (r.teacher_id ? h("a", { href: "#/person/" + r.teacher_id }, r.teacher) : r.teacher) : ""),
      opts.teacher !== false && r.teacher ? " · " : "", r.course_title || ""),
    h("p", {}, r.body),
    r.reply_text ? h("div", { class: "reply" }, h("div", { class: "small muted" }, "Ответ преподавателя · " + fmtDay(r.reply_at)), r.reply_text) : null,
    r.hidden ? h("div", { class: "small warn-text" }, icon("eye"), " Скрыт методистом: ", r.hidden_reason || "без причины") : null,
    opts.actions ? h("div", { class: "row" }, opts.actions(r)) : null);
}
function distribution(dist, total) {
  return h("div", { class: "dist" }, [5, 4, 3, 2, 1].map((s) => {
    const n = Number((dist || {})[s] || 0);
    return h("div", { class: "dist-row" }, h("span", {}, s + " ★"), bar(total ? n / total * 100 : 0), h("small", {}, n));
  }));
}

// ------------------------------------------------------------------ ролик из сцен (плеер: пуск/пауза, шкала, субтитры)
function scenePlayer(scenes, opts = {}) {
  scenes = (scenes || []).filter((s) => s && s.title);
  if (!scenes.length) return null;
  const len = (s) => Math.max(3, Number(s.seconds) || 6);
  const starts = scenes.reduce((acc, s, i) => { acc.push(i ? acc[i - 1] + len(scenes[i - 1]) : 0); return acc; }, []);
  const total = starts[starts.length - 1] + len(scenes[scenes.length - 1]);
  let t = 0, playing = false, timer = 0, shown = -1;
  const stage = h("div", { class: "player-stage" });
  const caption = h("div", { class: "player-caption", "aria-live": "polite" });
  const time = h("span", { class: "player-time" });
  const playBtn = h("button", { class: "btn primary", type: "button", onclick: () => (playing ? pause() : play()) });
  const segs = scenes.map((s, i) => h("button", { type: "button", class: "seg", style: { "flex-grow": String(len(s)) }, title: s.title,
    "aria-label": `Перейти к сцене ${i + 1}: ${s.title}`, onclick: () => { t = starts[i]; draw(); } }, h("span")));
  const indexAt = (x) => { for (let i = scenes.length - 1; i >= 0; i--) if (x >= starts[i]) return i; return 0; };
  function draw() {
    const i = Math.min(indexAt(t), scenes.length - 1);
    const s = scenes[i];
    if (i !== shown) {
      shown = i;
      stage.replaceChildren(h("div", { class: "scene-top" }, h("span", { class: "scene-ico" }, iconOf(s.icon)), h("span", { class: "small muted" }, `Сцена ${i + 1} из ${scenes.length}`)),
        h("h3", {}, s.title),
        (s.points || []).length ? h("ul", { class: "scene-points" }, s.points.map((p) => h("li", {}, icon("check"), p))) : null);
      caption.textContent = s.text || s.title;
    }
    segs.forEach((b, k) => {
      const pct = Math.max(0, Math.min(1, (t - starts[k]) / len(scenes[k]))) * 100;
      b.firstChild.style.setProperty("width", pct + "%");
      b.classList.toggle("on", k === i);
    });
    time.textContent = mmss(t) + " / " + mmss(total);
    playBtn.replaceChildren(icon(playing ? "pause" : "play"), playing ? "Пауза" : t >= total ? "Смотреть снова" : t > 0 ? "Продолжить" : (opts.cta || "Смотреть ролик"));
  }
  function tick() {
    if (!document.body.contains(stage)) { pause(); return; }
    t = Math.min(total, t + 0.25);
    if (t >= total) pause(); else draw();
  }
  function play() { if (t >= total) t = 0; playing = true; clearInterval(timer); timer = setInterval(tick, 250); draw(); }
  function pause() { playing = false; clearInterval(timer); draw(); }
  const step = (d) => () => { t = starts[Math.max(0, Math.min(scenes.length - 1, indexAt(t) + d))]; draw(); };
  draw();
  return h("div", { class: "player" },
    h("div", { class: "player-screen" }, opts.label ? h("div", { class: "player-label" }, icon("video"), opts.label) : null, stage),
    h("div", { class: "player-bar" }, playBtn, iconBtn("chev", "Следующая сцена", step(1)),
      h("div", { class: "player-track" }, segs), time),
    h("div", { class: "player-sub" }, caption));
}

// ------------------------------------------------------------------ тест: вопросы → проверка → разбор → пересдача
let quizSeq = 0;
function quizBox(questions, submit, opts = {}) {
  const box = h("div", { class: "quiz" });
  const uid = ++quizSeq;
  function form() {
    const answers = {};
    const left = h("span", { class: "small muted" });
    const upd = () => { const n = questions.length - Object.keys(answers).length; left.textContent = n ? "Осталось ответить: " + n : "Все ответы выбраны"; };
    const send = btn(opts.submitLabel || "Проверить ответы", { cls: "primary", icon: "check", onclick: async (e) => {
      if (Object.keys(answers).length < questions.length) { flash("Ответьте на все вопросы", "error"); return; }
      const b = e.currentTarget; b.disabled = true;
      try { result(await submit(answers)); } catch (err) { flash(err.message, "error"); b.disabled = false; }
    } });
    upd();
    box.replaceChildren(...questions.map((q, i) => h("fieldset", { class: "q" }, h("legend", {}, `${i + 1}. ${q.q}`),
      q.options.map((o, j) => h("label", { class: "opt" }, h("input", { type: "radio", name: `qz${uid}_${q.n}`, value: j,
        onchange: () => { answers[String(q.n)] = String(j); upd(); } }), h("span", {}, o))))),
    h("div", { class: "row" }, send, left));
  }
  function result(r) {
    const byN = Object.fromEntries((r.review || []).map((x) => [String(x.n), x]));
    const correct = r.correct ?? (r.review || []).filter((x) => x.ok).length;
    box.replaceChildren(
      h("div", { class: "quiz-result " + (r.passed ? "ok" : "bad") }, icon(r.passed ? "check" : "info"),
        h("div", {}, h("b", {}, r.passed ? "Тест пройден" : "Пока не получилось — разберите ошибки и попробуйте ещё раз"),
          h("div", { class: "small" }, `Верно ${correct} из ${r.total} · ${fmtNum(r.score)}%` + (r.pass_score ? ` · для зачёта нужно ${fmtNum(r.pass_score)}%` : ""))),
        r.points_awarded ? h("span", { class: "badge ok" }, "+" + r.points_awarded + " баллов") : null),
      ...questions.map((q, i) => {
        const x = byN[String(q.n)] || {};
        return h("div", { class: "q-review " + (x.ok ? "ok" : "bad") }, h("b", {}, `${i + 1}. ${q.q}`),
          h("div", { class: "small" }, icon(x.ok ? "check" : "x"), " Ваш ответ: ", x.your === null || x.your === undefined ? "нет ответа" : q.options[x.your]),
          !x.ok && x.answer !== undefined ? h("div", { class: "small" }, "Правильно: ", h("b", {}, q.options[x.answer])) : null,
          x.explain ? h("div", { class: "small muted" }, x.explain) : null);
      }),
      h("div", { class: "row" }, btn("Пройти ещё раз", { icon: "refresh", onclick: form }), opts.after ? opts.after(r) : null));
    if (opts.onResult) opts.onResult(r);
  }
  form();
  return box;
}

// ------------------------------------------------------------------ итоги курса: тесты, сертификат, навыки
function courseOutcome(c, opts = {}) {
  const f = c.final_test || {};
  return h("div", { class: "outcome" },
    (c.skills || []).length ? h("div", {}, h("h4", {}, icon("check"), "Что будете уметь после курса"), h("ul", { class: "ticks" }, c.skills.map((s) => h("li", {}, s)))) : null,
    h("div", {}, h("h4", {}, icon("target"), "Как проверяем знания"),
      h("ul", { class: "plain" },
        c.quizzes ? h("li", {}, h("b", {}, "После каждой краткой теории — лёгкий тест "), `(${plural(c.quizzes, "тест", "теста", "тестов")} по 3 вопроса, пересдавать можно сколько угодно).`) : null,
        h("li", {}, h("b", {}, "Домашние задания "), "проверяет преподаватель: балл и комментарий, при ошибках — возврат на доработку."),
        f.title ? h("li", {}, h("b", {}, f.title + ": "), `${plural(f.questions || 0, "вопрос", "вопроса", "вопросов")}, ${f.time_limit_min ? f.time_limit_min + " минут, " : ""}зачёт от ${fmtNum(f.pass_score)} баллов. ` +
          (f.description || "") + " Пересдача — без ограничений, засчитывается лучший результат.") : null),
      opts.full && (f.criteria || []).length ? h("details", { class: "more" }, h("summary", {}, "Условия допуска к итоговому тесту"), h("ul", {}, f.criteria.map((k) => h("li", {}, k)))) : null),
    h("div", {}, h("h4", {}, icon("award"), "Документ после курса"),
      h("p", {}, c.certificate_title || "Сертификат о прохождении курса"),
      h("p", { class: "small muted" }, "Выдаётся автоматически сразу после сдачи итогового теста. Номер сертификата можно проверить на сайте; файл PDF или PNG скачивается из профиля — ученик и родитель.")),
    c.project_text ? h("div", {}, h("h4", {}, icon("layers"), "Итоговый проект"), h("p", {}, c.project_text)) : null,
    h("div", { class: "row small muted" }, c.hours ? h("span", {}, icon("clock"), " " + plural(c.hours, "академический час", "академических часа", "академических часов")) : null,
      c.lessons_count ? h("span", {}, "· " + plural(c.lessons_count, "урок", "урока", "уроков")) : null,
      c.modules_count ? h("span", {}, "· " + plural(c.modules_count, "модуль", "модуля", "модулей")) : null));
}

function previewDialog(courseId) {
  const box = h("div", { class: "stack" }, h("div", { class: "skeleton" }));
  modal("Пробный урок", box, { cls: "wide" });
  (async () => {
    try {
      const p = await api("GET", `/courses/${courseId}/preview`);
      box.replaceChildren(h("div", { class: "small muted" }, p.course_title + " · урок «" + p.title + "» · чтение " + (p.theory_min || 7) + " мин"),
        p.teacher ? h("div", { class: "row" }, avatarEl(p.teacher), h("span", {}, "Ведёт ", h("a", { href: "#/person/" + p.teacher.id }, p.teacher.name))) : null,
        h("h3", {}, "1. Краткая теория"), md(p.theory_md),
        ...((p.quiz || []).length ? [h("h3", {}, "2. Проверьте себя"), quizBox(p.quiz, (answers) => api("POST", `/courses/${courseId}/preview/check`, { answers }))] : []));
    } catch (e) { box.replaceChildren(h("p", {}, e.message)); }
  })();
}

// ------------------------------------------------------------------ направление
VIEWS.direction = async (slug) => {
  const d = await api("GET", "/directions/" + encodeURIComponent(slug || ""));
  const courses = d.courses || [];
  const minPrice = courses.length ? Math.min(...courses.map((c) => Number(c.price) || 0)) : null;
  const courseBlock = (c) => h("article", { class: "card dcourse" },
    h("div", { class: "dcourse-head" },
      h("img", { src: courseImage(c), alt: "", loading: "lazy" }),
      h("div", { class: "grow" }, h("div", { class: "row" }, ageBadge(c.age_group), c.starts_at ? h("span", { class: "badge muted" }, "старт " + fmtDay(c.starts_at)) : null),
        h("h3", {}, c.title), h("p", { class: "muted" }, c.description),
        h("div", { class: "row small" }, (c.teacher_list || []).map((t) => h("a", { class: "row", href: "#/person/" + t.id }, avatarEl(t, "sm"), t.name, " ", stars(t.rating))))),
      h("div", { class: "dcourse-price" }, h("div", { class: "price" }, fmtMoney(c.price)), h("div", { class: "small muted" }, "за весь курс"),
        btn("Подробнее и запись", { href: "#/course/" + c.course_id, cls: "primary", icon: "arrow" }),
        c.preview_lesson_id ? btn("Пробный урок", { cls: "ghost", icon: "book", onclick: () => previewDialog(c.course_id) }) : null)),
    courseOutcome(c));
  const content = h("div", { class: "direction" },
    h("section", { class: "dir-hero" },
      h("div", {}, h("a", { class: "small", href: "#/catalog" }, "← Все курсы"),
        h("h1", {}, d.title), h("p", { class: "lead" }, d.tagline), h("p", {}, d.about),
        d.audience ? h("p", { class: "muted" }, h("b", {}, "Кому подойдёт: "), d.audience) : null,
        h("div", { class: "row" }, btn("Выбрать курс", { cls: "primary big", onclick: () => document.getElementById("dir-courses")?.scrollIntoView({ block: "start" }) }),
          minPrice !== null ? h("span", { class: "muted" }, plural(courses.length, "курс", "курса", "курсов") + " · от " + fmtMoney(minPrice)) : null)),
      scenePlayer(d.promo, { label: "Ролик о направлении" })),
    (d.skills || []).length ? h("section", { class: "card" }, h("h2", {}, "Чему научитесь"), h("ul", { class: "ticks cols" }, d.skills.map((s) => h("li", {}, s)))) : null,
    (d.careers || []).length ? h("section", { class: "card" }, h("h2", {}, "Куда можно пойти после обучения"),
      h("p", { class: "muted small" }, "Курс даёт базу. Для работы обычно нужен ещё следующий уровень и проекты в портфолио — мы подскажем, что учить дальше."),
      h("div", { class: "careers" }, d.careers.map((k) => h("div", { class: "career" }, h("b", {}, k.title), k.salary ? h("span", { class: "badge ok" }, k.salary) : null, h("p", { class: "small" }, k.text))))) : null,
    h("section", { id: "dir-courses" }, h("h2", { class: "section-title" }, "Курсы направления"),
      courses.length ? h("div", { class: "stack" }, courses.map(courseBlock)) : card(null, empty("Набор на курсы скоро откроется", "book"))),
    (d.teachers || []).length ? h("section", { class: "card" }, h("h2", {}, "Преподаватели"),
      h("p", { class: "muted small" }, "Рейтинг складывается из оценок учеников, которые оплатили и проходят курс у преподавателя. Нажмите на карточку — откроется профиль с отзывами и всеми курсами преподавателя."),
      h("div", { class: "people" }, d.teachers.map(teacherCard))) : null,
    (d.reviews || []).length ? h("section", { class: "card" }, h("h2", {}, "Отзывы учеников"), h("div", { class: "reviews" }, d.reviews.map((r) => reviewItem(r)))) : null,
    d.library_count ? h("section", { class: "card note" }, icon("book"), h("div", {}, h("b", {}, `В библиотеке направления ${plural(d.library_count, "материал", "материала", "материалов")}`),
      h("div", { class: "small muted" }, "Статьи и видеоразборы доступны ученикам в личном кабинете, в разделе «Материалы»."))) : null);
  if (!state.token) return [d.title, "", h("div", { class: "wrap section" }, content)];
  return [d.title, d.tagline, content];
};

// ------------------------------------------------------------------ публичный профиль преподавателя / методиста
VIEWS.person = async (id) => {
  const p = await api("GET", "/people/" + id);
  const total = Object.values(p.distribution || {}).reduce((s, n) => s + Number(n), 0);
  const isMe = state.user && state.user.id === p.id;
  const content = h("div", { class: "stack" },
    h("section", { class: "card person-head" },
      avatarEl(p, "xl"),
      h("div", { class: "grow" },
        h("h2", {}, p.name), h("div", { class: "muted" }, p.headline || (p.is_methodist ? "Методист" : "Преподаватель")),
        h("div", { class: "row" }, p.is_teacher ? stars(p.rating, p.reviews || 0) : null,
          (p.directions || []).map((d) => h("a", { class: "chip", href: "#/direction/" + d.slug }, d.title))),
        kv([p.experience_years ? ["Опыт", plural(p.experience_years, "год", "года", "лет")] : null, p.education ? ["Образование", p.education] : null,
          p.city ? ["Город", p.city] : null, p.is_teacher ? ["Провёл уроков", fmtNum(p.lessons_given || 0)] : null,
          p.is_teacher ? ["Учеников", fmtNum(p.students_taught || 0)] : null])),
      h("div", { class: "stack" }, isMe ? btn("Редактировать профиль", { href: "#/profile", icon: "edit" }) : null,
        state.token && state.role !== "teacher" && !isMe ? btn("Написать", { href: "#/chatwith/" + p.id, icon: "chat", cls: "ghost" }) : null)),
    p.about ? card("О себе", h("p", { class: "pre" }, p.about)) : null,
    (p.courses || []).length ? h("section", { class: "card" }, h("h2", {}, p.is_teacher ? "Курсы преподавателя" : "Курсы под руководством методиста"),
      h("p", { class: "muted small" }, "Понравилась подача? Здесь все курсы, которые ведёт этот преподаватель, — можно сразу записаться."),
      h("div", { class: "s-courses" }, p.courses.map((c) => courseTile(c, { short: true })))) : null,
    p.is_teacher ? h("section", { class: "card" }, h("h2", {}, "Отзывы учеников"),
      h("div", { class: "grid g3" }, h("div", { class: "rating-box" }, h("div", { class: "big " + ratingTone(p.rating) }, p.rating !== null && p.rating !== undefined ? fmtNum(p.rating) : "—"),
        stars(p.rating), h("div", { class: "small muted" }, plural(total, "оценка", "оценки", "оценок")), distribution(p.distribution, total)),
        h("div", { class: "span2 reviews" }, (p.reviews_list || []).length ? p.reviews_list.map((r) => reviewItem(r, { teacher: false })) : empty("Отзывов пока нет", "star"))),
      h("p", { class: "small muted" }, "Оставить отзыв может только ученик, который оплатил курс этого преподавателя и побывал хотя бы на одном уроке.")) : null);
  if (!state.token) return [p.name, "", h("div", { class: "wrap section" }, h("a", { class: "small", href: "#/catalog" }, "← Каталог курсов"), h("br"), h("br"), content)];
  return [p.name, p.headline || "", content];
};

// ------------------------------------------------------------------ урок: краткая теория → тест → видео → лекция → задание
function materialsEditor(s) {
  const quiz = (s.quiz_edit || []).map((q) => ({ ...q, options: [...(q.options || [])] }));
  modal("Материалы урока: " + s.title, (close) => {
    const theory = h("textarea", { rows: 12, maxlength: 12000 }, s.theory_md || "");
    const mins = h("input", { type: "number", min: 3, max: 15, value: s.theory_min || 7 });
    const lecture = h("textarea", { rows: 14, maxlength: 40000 }, s.lecture_md || "");
    const qbox = h("div", { class: "stack" });
    const drawQ = () => qbox.replaceChildren(...quiz.map((q, i) => h("fieldset", { class: "q-edit" }, h("legend", {}, "Вопрос " + (i + 1)),
      h("input", { value: q.q || "", placeholder: "Текст вопроса", oninput: (e) => { q.q = e.target.value; } }),
      h("textarea", { rows: 3, placeholder: "Варианты ответа — каждый с новой строки", oninput: (e) => { q.options = e.target.value.split("\n").filter((x) => x.trim()); } }, (q.options || []).join("\n")),
      h("div", { class: "grid g2" }, h("label", {}, "Номер правильного варианта", h("input", { type: "number", min: 1, value: (Number(q.answer) || 0) + 1, oninput: (e) => { q.answer = Number(e.target.value) - 1; } })),
        h("label", {}, "Пояснение к ответу", h("input", { value: q.explain || "", oninput: (e) => { q.explain = e.target.value; } }))),
      btn("Удалить вопрос", { cls: "small ghost", icon: "trash", onclick: () => { quiz.splice(i, 1); drawQ(); } }))),
      btn("Добавить вопрос", { cls: "small", icon: "plus", onclick: () => { quiz.push({ q: "", options: [], answer: 0, explain: "" }); drawQ(); } }));
    drawQ();
    return h("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault();
      const b = e.target.querySelector("button[type=submit]"); b.disabled = true;
      try {
        await api("PUT", `/lessons/${s.lesson_id}/materials`, { theory_md: theory.value, theory_min: Number(mins.value), lecture_md: lecture.value, quiz });
        close(); flash("Материалы урока сохранены"); render();
      } catch (err) { flash(err.message, "error"); b.disabled = false; }
    } },
    h("div", { class: "grid g3" }, h("label", { class: "span2" }, "Краткая теория (5–10 минут чтения). Заголовки — «## », списки — «- », код — ```", theory), h("label", {}, "Минут на чтение", mins)),
    h("h3", {}, "Лёгкий тест после теории"), qbox,
    h("label", {}, "Полная лекция", lecture),
    h("div", { class: "row" }, h("button", { class: "btn primary", type: "submit" }, icon("check"), "Сохранить"), h("button", { class: "btn ghost", type: "button", onclick: close }, "Отмена")));
  }, { cls: "wide" });
}

VIEWS.lesson = async (id) => {
  const s = await api("GET", "/lessons/" + id + "/study");
  const isStudent = state.role === "student";
  const qr = s.quiz_result || {};
  const back = isStudent ? "#/learn/" + s.course_id : state.role === "teacher" ? "#/groups" : "#/constructor";
  const stepHead = (n, title, sub, done) => h("div", { class: "step-head" }, h("span", { class: "step-n" + (done ? " done" : "") }, done ? icon("check") : String(n)),
    h("div", {}, h("h2", {}, title), sub ? h("div", { class: "small muted" }, sub) : null));
  const nav = h("div", { class: "row between lesson-nav" },
    s.prev_id ? btn("← Предыдущий урок", { href: "#/lesson/" + s.prev_id, cls: "ghost" }) : h("span"),
    h("a", { href: back, class: "small" }, "К списку уроков"),
    s.next_id ? btn("Следующий урок", { href: "#/lesson/" + s.next_id, icon: "arrow" }) : h("span"));
  if (!s.open && !s.can_edit) {
    return [s.title, s.course_title, card(null, empty("Материалы урока откроются " + (s.opens_at ? fmtWhen(s.opens_at) : "ближе к занятию"), "lock")), nav];
  }
  const content = [
    h("div", { class: "lesson-top card" },
      h("div", { class: "grow" }, h("div", { class: "small muted" }, `${s.course_title} · ${s.module_title || ""} · урок ${s.number} из ${s.lessons_total}`),
        h("div", { class: "row small" }, icon("calendar"), fmtWhen(s.scheduled_at), "·", (s.duration_min || 45) + " мин", badge(s.status))),
      s.teacher ? h("a", { class: "row", href: "#/person/" + s.teacher.id }, avatarEl(s.teacher), h("div", {}, h("b", {}, s.teacher.name), h("div", { class: "small" }, stars(s.teacher.rating, s.teacher.reviews)))) : null,
      s.can_edit ? btn("Редактировать материалы", { icon: "edit", onclick: () => materialsEditor(s) }) : null),
    h("ol", { class: "lesson-plan" },
      h("li", {}, "Краткая теория · " + (s.theory_min || 7) + " мин"), h("li", {}, "Лёгкий тест"), h("li", {}, "Видеоурок"), h("li", {}, "Полная лекция"), h("li", {}, "Домашнее задание")),
    h("section", { class: "card step" }, stepHead(1, "Краткая теория", "Прочитайте перед занятием — примерно " + (s.theory_min || 7) + " минут"),
      s.theory_md ? md(s.theory_md) : empty("Теорию к этому уроку ещё готовят", "book")),
    h("section", { class: "card step" }, stepHead(2, "Лёгкий тест", isStudent ? (qr.attempts ? `Попыток: ${qr.attempts} · лучший результат ${fmtNum(qr.best_score)}%` : "3 вопроса по краткой теории, зачёт от 60 %") : "Так тест видит ученик", qr.passed),
      (s.quiz || []).length ? (isStudent ? quizBox(s.quiz, (answers) => api("POST", `/student/lessons/${s.lesson_id}/quiz`, { answers }))
        : h("ol", {}, s.quiz.map((q) => h("li", {}, q.q, h("div", { class: "small muted" }, q.options.join(" · "))))))
        : empty("Теста к этому уроку нет", "check")),
    h("section", { class: "card step" }, stepHead(3, "Видеоурок", s.video?.viewed ? "Просмотрено" : (s.video?.progress_pct ? `Просмотрено ${Math.round(s.video.progress_pct)} %` : "Запись занятия и объяснение преподавателя"), s.video?.viewed),
      s.video?.has_video ? h("div", { class: "row" }, btn(s.video.viewed ? "Пересмотреть" : "Смотреть видеоурок", { cls: s.video.viewed ? "" : "primary", icon: "play", onclick: () => openVideo(s.lesson_id, s.title) }),
        s.video.progress_pct && !s.video.viewed ? bar(s.video.progress_pct) : null) : empty("Видео появится после занятия", "video")),
    h("section", { class: "card step" }, stepHead(4, "Полная лекция", "Подробный конспект: теория, разбор примера, типичные ошибки и вопросы для самопроверки"),
      s.lecture_md ? h("details", { class: "lecture", open: !isStudent || !!qr.passed }, h("summary", {}, "Открыть лекцию"), md(s.lecture_md)) : empty("Лекцию ещё готовят", "file")),
    h("section", { class: "card step" }, stepHead(5, "Домашнее задание", "Проверяет преподаватель — балл и комментарий"),
      s.homework_task ? h("p", {}, s.homework_task) : h("p", { class: "muted" }, "К этому уроку задания нет."),
      isStudent && s.homework_task ? btn("Сдать задание", { href: "#/learn/" + s.course_id, icon: "send" }) : null),
    nav];
  return [s.title, s.course_title, content];
};

// ------------------------------------------------------------------ библиотека направления
function libraryForm(item, directions) {
  formDialog(item ? "Изменить материал" : "Новый материал", [
    { name: "discipline", label: "Направление", type: "select", options: directions.map((d) => [d.discipline, d.title]), value: item?.discipline, required: true },
    { name: "kind", label: "Вид", type: "select", options: [["article", "Статья"], ["video", "Видеоразбор (главы)"]], value: item?.kind || "article" },
    { name: "title", label: "Название", required: true, maxlength: 200, value: item?.title },
    { name: "summary", label: "Коротко — о чём материал", maxlength: 600, value: item?.summary },
    { name: "level", label: "Уровень", type: "select", options: ["Начальный", "Средний", "Продвинутый"], value: item?.level },
    { name: "minutes", label: "Минут на изучение", type: "number", min: 1, max: 180, value: item?.minutes || 10 },
    { name: "body_md", label: "Текст (для статьи). Заголовки — «## », списки — «- »", type: "textarea", maxlength: 40000, value: item?.body_md },
    { name: "chapters", label: "Главы видео — каждая с новой строки: «Заголовок | пояснение»", type: "textarea",
      value: (item?.chapters || []).map((c) => c.title + " | " + (c.text || "")).join("\n") },
    { name: "published", label: "Опубликовать для учеников", type: "switch", value: item ? item.published : true }],
  "Сохранить", (data) => api("POST", "/library", { ...data, id: item?.id,
    chapters: (data.chapters || "").split("\n").filter((x) => x.trim()).map((line) => { const [t, ...rest] = line.split("|"); return { title: t.trim(), text: rest.join("|").trim(), seconds: 8 }; }) }),
  { ok: "Материал сохранён", cls: "wide" });
}

VIEWS.library = async () => {
  const want = hashQuery().get("d");
  const L = await api("GET", "/library" + (want ? "?discipline=" + encodeURIComponent(want) : ""));
  const dirs = L.directions || [];
  const chips = h("div", { class: "chips" }, dirs.map((d) => h("a", { class: "chip", href: "#/library?d=" + encodeURIComponent(d.discipline), "aria-pressed": String(d.discipline === L.current) },
    d.title, d.mine ? " ·  моё" : "", h("span", { class: "small muted" }, " " + d.items))));
  const item = (x) => h("a", { class: "lib-item" + (x.done ? " done" : ""), href: "#/libitem/" + x.id },
    h("span", { class: "ico-box" }, icon(x.kind === "video" ? "video" : "file")),
    h("div", { class: "grow" }, h("b", {}, x.title), h("div", { class: "small muted" }, x.summary),
      h("div", { class: "row small muted" }, x.kind === "video" ? "Видеоразбор" : "Статья", "·", x.level, "·", x.minutes + " мин", x.author ? "· " + x.author : null, x.published === false ? h("span", { class: "badge warn" }, "черновик") : null)),
    x.done ? h("span", { class: "badge ok" }, icon("check"), "изучено") : null);
  const content = [
    h("p", { class: "muted" }, isStudentLike() ? "Здесь всё, что можно изучать по вашему направлению: лекции ваших уроков, статьи и видеоразборы от преподавателей, другие курсы." :
      "Библиотека направлений: статьи и видеоразборы для учеников. Можно добавлять свои материалы."),
    chips,
    L.direction ? h("div", { class: "row between" }, h("div", {}, h("h2", {}, L.direction.title), h("div", { class: "muted small" }, L.direction.tagline)),
      h("div", { class: "row" }, btn("О направлении", { href: "#/direction/" + L.direction.slug, cls: "ghost small" }),
        L.can_edit ? btn("Добавить материал", { cls: "primary small", icon: "plus", onclick: () => libraryForm(null, dirs) }) : null)) : null,
    (L.lectures || []).length ? h("section", { class: "card" }, h("h2", {}, icon("book"), "Лекции и теория ваших уроков"),
      h("div", { class: "list" }, L.lectures.map((l) => h("a", { class: "item", href: "#/lesson/" + l.lesson_id },
        h("span", { class: "ico-box" }, icon("book")), h("div", { class: "meta" }, h("div", { class: "t" }, l.title), h("div", { class: "s" }, l.course_title + " · теория " + (l.theory_min || 7) + " мин" + (l.has_lecture ? " + лекция" : ""))),
        l.quiz_passed ? h("span", { class: "badge ok" }, "тест пройден") : h("span", { class: "badge muted" }, "тест не пройден"))))) : null,
    h("section", { class: "card" }, h("h2", {}, icon("file"), "Статьи и видеоразборы"),
      (L.items || []).length ? h("div", { class: "stack" }, L.items.map(item)) : empty("Материалов пока нет", "book")),
    (L.other_courses || []).length ? h("section", { class: "card" }, h("h2", {}, "Ещё курсы этого направления"),
      h("div", { class: "s-courses" }, L.other_courses.map((c) => courseTile(c, { short: true })))) : null];
  return ["Материалы", "Видеоуроки, лекции и статьи по направлению", content];
};
function isStudentLike() { return state.role === "student" || state.role === "parent"; }

VIEWS.libitem = async (id) => {
  const x = await api("GET", "/library/" + id);
  const content = [
    h("a", { class: "small", href: "#/library?d=" + encodeURIComponent(x.discipline) }, "← Материалы направления"),
    h("section", { class: "card article" },
      h("div", { class: "row small muted" }, x.direction_title || x.discipline, "·", x.kind === "video" ? "Видеоразбор" : "Статья", "·", x.level, "·", x.minutes + " мин",
        x.author_id ? h("a", { href: "#/person/" + x.author_id }, "· " + x.author) : null),
      x.summary ? h("p", { class: "lead" }, x.summary) : null,
      x.kind === "video" ? scenePlayer(x.chapters, { label: "Видеоразбор", cta: "Смотреть" }) : null,
      x.kind === "video" && (x.chapters || []).length ? h("ol", { class: "chapters" }, x.chapters.map((c) => h("li", {}, h("b", {}, c.title), c.text ? h("div", { class: "small muted" }, c.text) : null))) : null,
      x.body_md ? md(x.body_md) : null,
      h("div", { class: "row" },
        btn(x.done ? "Изучено ✓ (снять отметку)" : "Отметить как изученное", { cls: x.done ? "" : "primary", icon: "check",
          onclick: (e) => act(e.currentTarget, () => api("POST", `/library/${x.id}/done`, { done: !x.done }), x.done ? "Отметка снята" : "Отмечено как изученное") }),
        x.can_edit ? btn("Изменить", { icon: "edit", onclick: async () => libraryForm(x, (await api("GET", "/library")).directions || []) }) : null,
        x.can_edit ? btn("Удалить", { cls: "danger ghost", icon: "trash", onclick: async (e) => {
          if (await confirmDialog("Удалить материал?", `«${x.title}» исчезнет из библиотеки.`, { danger: true, ok: "Удалить" })) {
            try { await api("DELETE", "/library/" + x.id); flash("Материал удалён"); location.hash = "#/library?d=" + encodeURIComponent(x.discipline); } catch (err) { flash(err.message, "error"); }
          }
        } }) : null))];
  return [x.title, x.direction_title || x.discipline, content];
};

// ------------------------------------------------------------------ отзывы
function starPicker(value) {
  let v = Number(value) || 0;
  const wrap = h("div", { class: "star-pick", role: "radiogroup", "aria-label": "Оценка" });
  const draw = () => wrap.querySelectorAll("button").forEach((b, i) => { b.classList.toggle("on", i < v); b.setAttribute("aria-checked", String(i + 1 === v)); });
  for (let i = 1; i <= 5; i++) wrap.append(h("button", { type: "button", role: "radio", "aria-label": i + " из 5", onclick: () => { v = i; draw(); } }, "★"));
  draw();
  return { el: wrap, get: () => v };
}
function reviewForm(t) {
  const r = t.review;
  modal((r ? "Изменить отзыв: " : "Отзыв о преподавателе: ") + t.name, (close) => {
    const pick = starPicker(r?.rating);
    const text = h("textarea", { rows: 6, maxlength: 1500, placeholder: "Что понравилось, что можно улучшить: подача, темп, обратная связь по заданиям…" }, r?.body || "");
    return h("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault();
      if (!pick.get()) { flash("Поставьте оценку от 1 до 5", "error"); return; }
      if (text.value.trim().length < 20) { flash("Напишите хотя бы пару предложений — от 20 символов", "error"); return; }
      const b = e.target.querySelector("button[type=submit]"); b.disabled = true;
      try {
        await api("POST", "/reviews", { teacher_id: t.id, course_id: t.course_id, rating: pick.get(), body: text.value.trim() });
        close(); flash("Спасибо! Отзыв опубликован"); render();
      } catch (err) { flash(err.message, "error"); b.disabled = false; }
    } }, h("div", { class: "small muted" }, "Курс: " + t.course_title), h("label", {}, "Оценка", pick.el), h("label", {}, "Отзыв", text),
      h("div", { class: "row" }, h("button", { class: "btn primary", type: "submit" }, icon("send"), "Опубликовать"), h("button", { class: "btn ghost", type: "button", onclick: close }, "Отмена")));
  });
}

VIEWS.reviews = async () => {
  const d = await api("GET", "/reviews");
  if (d.role === "student") {
    const list = d.can_review || [];
    return ["Отзывы", "Оцените преподавателей ваших оплаченных курсов", [
      h("p", { class: "muted" }, "Отзыв может оставить только ученик, который оплатил курс у преподавателя и побывал хотя бы на одном уроке. Оценку можно изменить в любой момент."),
      list.length ? h("div", { class: "stack" }, list.map((t) => h("section", { class: "card" },
        h("div", { class: "row between" }, h("a", { class: "row", href: "#/person/" + t.id }, avatarEl(t, "lg"), h("div", {}, h("b", {}, t.name), h("div", { class: "small muted" }, t.course_title), stars(t.rating, t.reviews))),
          t.review ? h("div", { class: "row" }, btn("Изменить", { icon: "edit", onclick: () => reviewForm(t) }),
            btn("Удалить", { cls: "ghost", icon: "trash", onclick: async (e) => { if (await confirmDialog("Удалить отзыв?", "Ваша оценка перестанет учитываться в рейтинге преподавателя.", { danger: true, ok: "Удалить" })) act(e.target, () => api("DELETE", "/reviews/" + t.review.id), "Отзыв удалён"); } }))
            : btn("Оставить отзыв", { cls: "primary", icon: "star", onclick: () => reviewForm(t) })),
        t.review ? reviewItem({ ...t.review, teacher: null }, { teacher: false }) : null)))
        : card(null, empty("Оценивать пока некого: отзыв можно оставить после оплаты курса и первого урока", "star"))]];
  }
  if (d.role === "teacher") {
    const items = d.items || [];
    const total = Object.values(d.distribution || {}).reduce((s, n) => s + Number(n), 0);
    const replyBtn = (r) => btn(r.reply_text ? "Изменить ответ" : "Ответить", { cls: "small", icon: "chat", onclick: () => formDialog("Ответ на отзыв", [
      { name: "text", label: "Ответ увидят все, кто откроет ваш профиль. Пустой текст — удалить ответ.", type: "textarea", maxlength: 1500, value: r.reply_text }],
    "Сохранить", (data) => api("POST", `/reviews/${r.id}/reply`, { text: data.text || "" }), { ok: "Ответ сохранён" }) });
    return ["Отзывы обо мне", "Оценки учеников и ваши ответы", [
      h("div", { class: "grid g3" }, h("section", { class: "card rating-box" }, h("div", { class: "big " + ratingTone(d.rating) }, d.rating !== null && d.rating !== undefined ? fmtNum(d.rating) : "—"),
        stars(d.rating), h("div", { class: "small muted" }, plural(total, "оценка", "оценки", "оценок")), distribution(d.distribution, total), h("br"),
        btn("Мой публичный профиль", { href: "#/person/" + d.id, cls: "small ghost", icon: "eye" })),
        h("section", { class: "card span2" }, h("h2", {}, "Отзывы"), items.length ? h("div", { class: "reviews" }, items.map((r) => reviewItem(r, { teacher: false, actions: (x) => x.hidden ? null : replyBtn(x) }))) : empty("Отзывов пока нет", "star")))]];
  }
  const teachers = d.teachers || [];
  const items = d.items || [];
  const moderate = (r) => r.hidden ? btn("Вернуть", { cls: "small", icon: "eye", onclick: (e) => act(e.currentTarget, () => api("POST", `/reviews/${r.id}/moderate`, { hide: false }), "Отзыв снова виден") })
    : btn("Скрыть", { cls: "small ghost", icon: "x", onclick: () => formDialog("Скрыть отзыв", [{ name: "reason", label: "Причина (увидит ученик и преподаватель)", required: true, maxlength: 300 }],
      "Скрыть", (data) => api("POST", `/reviews/${r.id}/moderate`, { hide: true, reason: data.reason }), { ok: "Отзыв скрыт", danger: true }) });
  return ["Отзывы", "Рейтинг преподавателей и модерация отзывов", [
    h("section", { class: "card" }, h("h2", {}, "Рейтинг преподавателей"),
      table([{ key: "name", label: "Преподаватель", fmt: (v, r) => h("a", { class: "row", href: "#/person/" + r.id }, avatarEl(r, "sm"), v) },
        { key: "headline", label: "Должность" }, { key: "rating", label: "Рейтинг", fmt: (v, r) => h("span", { class: "rating-pill " + ratingTone(v) }, v !== null && v !== undefined ? fmtNum(v) : "—") },
        { key: "reviews", label: "Отзывов", num: true }], teachers)),
    h("section", { class: "card" }, h("h2", {}, "Все отзывы"), h("p", { class: "muted small" }, "Скрывайте только отзывы с оскорблениями, личными данными или не по теме курса. Негативный, но честный отзыв скрывать нельзя."),
      items.length ? h("div", { class: "reviews" }, items.map((r) => reviewItem(r, { actions: moderate }))) : empty("Отзывов нет", "star"))]];
};

// ------------------------------------------------------------------ сертификаты: просмотр, PDF и PNG (рисуются в браузере)
function wrapLines(g, text, maxW) {
  const words = String(text || "").split(/\s+/);
  const lines = [];
  let cur = "";
  for (const w of words) { const t = cur ? cur + " " + w : w; if (g.measureText(t).width > maxW && cur) { lines.push(cur); cur = w; } else cur = t; }
  if (cur) lines.push(cur);
  return lines;
}
async function certificateCanvas(no) {
  const d = await api("GET", "/certificates/" + encodeURIComponent(no) + "/document");
  const W = 1754, H = 1240;
  const cv = document.createElement("canvas"); cv.width = W; cv.height = H;
  const g = cv.getContext("2d");
  const font = (size, weight = 400) => { g.font = `${weight} ${size}px "Segoe UI", Arial, sans-serif`; };
  const text = (s, x, y, size, color = "#1d2433", weight = 400) => { font(size, weight); g.fillStyle = color; g.fillText(s, x, y); };
  g.fillStyle = "#fffdf7"; g.fillRect(0, 0, W, H);
  g.strokeStyle = "#24408e"; g.lineWidth = 8; g.strokeRect(48, 48, W - 96, H - 96);
  g.strokeStyle = "#c9a34a"; g.lineWidth = 2; g.strokeRect(72, 72, W - 144, H - 144);
  text("ОНЛАЙН-ШКОЛА «ВЕКТОР»", 130, 175, 30, "#24408e", 600);
  text("СЕРТИФИКАТ", 130, 290, 104, "#1d2433", 700);
  font(30); g.fillStyle = "#5a6275";
  wrapLines(g, d.certificate_title, 1450).slice(0, 2).forEach((l, i) => g.fillText(l, 130, 345 + i * 40));
  text("Настоящим подтверждается, что", 130, 450, 30, "#5a6275");
  text(d.student_name || "", 130, 530, 64, "#1d2433", 700);
  text("успешно освоил(а) программу курса и сдал(а) итоговый тест", 130, 590, 30, "#5a6275");
  font(46, 700); g.fillStyle = "#24408e";
  const tl = wrapLines(g, "«" + d.course_title + "»", 1450).slice(0, 2);
  tl.forEach((l, i) => g.fillText(l, 130, 665 + i * 56));
  let y = 665 + tl.length * 56 + 10;
  const facts = [d.direction_title ? "Направление: " + d.direction_title : null, d.hours ? "Объём: " + plural(d.hours, "академический час", "академических часа", "академических часов") : null,
    d.kor_score !== null && d.kor_score !== undefined ? "Итоговый тест: " + fmtNum(d.kor_score) + " из 100" : null,
    d.avg_score !== null && d.avg_score !== undefined ? "Средний балл за задания: " + fmtNum(d.avg_score) : null].filter(Boolean);
  text(facts.join("   ·   "), 130, y, 26, "#1d2433"); y += 55;
  const skills = (d.skills || []).slice(0, 6);
  if (skills.length) {
    text("Освоенные навыки:", 130, y, 26, "#24408e", 600); y += 40;
    font(23); g.fillStyle = "#1d2433";
    skills.forEach((s, i) => {
      const x = 130 + (i % 2) * 740, yy = y + Math.floor(i / 2) * 36;
      const line = wrapLines(g, s, 700)[0];
      g.fillText("• " + line + (line.length < s.length ? "…" : ""), x, yy);
    });
  }
  const by = H - 170;
  g.strokeStyle = "#c9a34a"; g.lineWidth = 1.5; g.beginPath(); g.moveTo(130, by - 50); g.lineTo(W - 130, by - 50); g.stroke();
  text("№ " + d.certificate_no + "   ·   дата выдачи " + fmtDay(d.issued_at), 130, by, 26, "#1d2433", 600);
  text("Преподаватель: " + ((d.teachers || []).join(", ") || "—") + (d.issued_by ? "   ·   Выдал: " + d.issued_by : ""), 130, by + 40, 24, "#5a6275");
  text("Проверка подлинности: " + location.origin + (d.verify_path || "/verify/" + d.certificate_no), 130, by + 78, 22, "#5a6275");
  const cx = W - 260, cy = H - 300;
  g.strokeStyle = "#24408e"; g.lineWidth = 6; g.beginPath(); g.arc(cx, cy, 110, 0, Math.PI * 2); g.stroke();
  g.lineWidth = 2; g.beginPath(); g.arc(cx, cy, 92, 0, Math.PI * 2); g.stroke();
  g.textAlign = "center"; text("ВЕКТОР", cx, cy - 8, 34, "#24408e", 700); text("онлайн-школа", cx, cy + 28, 20, "#24408e"); text(new Date(d.issued_at).getFullYear() + "", cx, cy + 60, 20, "#24408e", 600);
  g.textAlign = "left";
  if (d.status === "revoked") { g.save(); g.translate(W / 2, H / 2); g.rotate(-0.35); text("ОТОЗВАН", -260, 40, 150, "rgba(200,30,30,.35)", 800); g.restore(); }
  return { canvas: cv, doc: d };
}
function pdfFromJpeg(dataUrl, w, hgt) {
  const bin = atob(dataUrl.split(",")[1]);
  const img = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) img[i] = bin.charCodeAt(i);
  const pw = 842, ph = 595;
  const enc = new TextEncoder();
  const parts = [], offsets = [];
  let len = 0;
  const push = (x) => { const b = typeof x === "string" ? enc.encode(x) : x; parts.push(b); len += b.length; };
  const obj = (n, body) => { offsets[n] = len; push(n + " 0 obj\n"); body(); push("\nendobj\n"); };
  const content = `q ${pw} 0 0 ${ph} 0 0 cm /Im0 Do Q`;
  push("%PDF-1.4\n%âã\n");
  obj(1, () => push("<< /Type /Catalog /Pages 2 0 R >>"));
  obj(2, () => push("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"));
  obj(3, () => push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pw} ${ph}] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>`));
  obj(4, () => { push(`<< /Type /XObject /Subtype /Image /Width ${w} /Height ${hgt} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${img.length} >>\nstream\n`); push(img); push("\nendstream"); });
  obj(5, () => push(`<< /Length ${content.length} >>\nstream\n${content}\nendstream`));
  const xref = len;
  push("xref\n0 6\n0000000000 65535 f \n" + [1, 2, 3, 4, 5].map((n) => String(offsets[n]).padStart(10, "0") + " 00000 n \n").join("") +
    `trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`);
  return new Blob(parts, { type: "application/pdf" });
}
async function downloadCertificate(no, kind) {
  const { canvas } = await certificateCanvas(no);
  if (kind === "png") await new Promise((ok) => canvas.toBlob((b) => { saveBlob(b, no + ".png"); ok(); }, "image/png"));
  else saveBlob(pdfFromJpeg(canvas.toDataURL("image/jpeg", 0.92), canvas.width, canvas.height), no + ".pdf");
}
function certificateFile(c) { return downloadCertificate(c.certificate_no, "pdf").catch((e) => flash(e.message, "error")); }
function showCertificate(c) {
  const box = h("div", { class: "stack" }, h("div", { class: "skeleton" }));
  modal("Сертификат " + c.certificate_no, box, { cls: "wide" });
  (async () => {
    try {
      const { canvas } = await certificateCanvas(c.certificate_no);
      box.replaceChildren(h("img", { class: "cert-preview", src: canvas.toDataURL("image/png"), alt: "Сертификат " + c.certificate_no }),
        h("div", { class: "row" }, btn("Скачать PDF", { cls: "primary", icon: "download", onclick: (e) => act0(e.currentTarget, () => downloadCertificate(c.certificate_no, "pdf")) }),
          btn("Скачать PNG", { icon: "image", onclick: (e) => act0(e.currentTarget, () => downloadCertificate(c.certificate_no, "png")) }),
          btn("Проверить подлинность", { cls: "ghost", icon: "shield", href: c.public_path || "/verify/" + encodeURIComponent(c.certificate_no), target: "_blank" })));
    } catch (e) { box.replaceChildren(h("p", {}, e.message)); }
  })();
}
async function act0(b, fn) { b.disabled = true; try { await fn(); } catch (e) { flash(e.message, "error"); } finally { b.disabled = false; } }
function certCard(c) {
  return h("div", { class: "cert-card" },
    h("div", { class: "row between" }, h("span", { class: "no" }, c.certificate_no), c.status === "revoked" ? badge("revoked") : h("span", { class: "badge ok" }, icon("shield"), "действителен")),
    h("h3", {}, c.course_title), h("div", { class: "muted small" }, (c.student ? c.student + " · " : "") + "выдан " + fmtDay(c.issued_at) + (c.kor_score ? " · итоговый тест " + fmtNum(c.kor_score) : "")),
    h("div", { class: "row" }, btn("Посмотреть", { cls: "small primary", icon: "eye", onclick: () => showCertificate(c) }),
      btn("PDF", { cls: "small", icon: "download", onclick: (e) => act0(e.currentTarget, () => downloadCertificate(c.certificate_no, "pdf")) }),
      btn("PNG", { cls: "small", icon: "image", onclick: (e) => act0(e.currentTarget, () => downloadCertificate(c.certificate_no, "png")) })));
}

// ------------------------------------------------------------------ профиль: карточка «о себе» и фото
function resizePhoto(file) {
  return new Promise((resolve, reject) => {
    if (!/^image\/(png|jpeg|webp|gif|bmp)$/.test(file.type)) { reject(new Error("Выберите картинку: JPG, PNG или WebP")); return; }
    if (file.size > 15 * 1024 * 1024) { reject(new Error("Файл больше 15 МБ")); return; }
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      const side = Math.min(img.width, img.height);
      const cv = document.createElement("canvas"); cv.width = cv.height = 256;
      cv.getContext("2d").drawImage(img, (img.width - side) / 2, (img.height - side) / 2, side, side, 0, 0, 256, 256);
      URL.revokeObjectURL(url);
      let q = 0.86, data = cv.toDataURL("image/jpeg", q);
      while (data.length > 60000 && q > 0.4) { q -= 0.1; data = cv.toDataURL("image/jpeg", q); }
      resolve(data);
    };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error("Не удалось прочитать картинку")); };
    img.src = url;
  });
}
async function profileCardSection() {
  const c = await api("GET", "/me/card");
  state.avatar = c.avatar || null;
  const staff = state.role === "teacher" || state.role === "methodist";
  const photo = h("div", { class: "photo-box" }, avatarEl({ name: state.user?.full_name, avatar: c.avatar }, "xl"));
  const file = h("input", { type: "file", accept: "image/png,image/jpeg,image/webp", class: "visually-hidden", onchange: async (e) => {
    const f = e.target.files[0]; if (!f) return;
    try {
      const data = await resizePhoto(f);
      await api("PUT", "/me/avatar", { image: data });
      state.avatar = data; flash("Фото обновлено"); render();
    } catch (err) { flash(err.message, "error"); }
  } });
  const f = (name, label, opts = {}) => field({ name, label, value: c[name], ...opts });
  const form = h("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault();
    const data = {};
    for (const k of ["headline", "about", "experience_years", "education", "city", "interests"]) {
      const el = e.target.elements[k];
      if (el) data[k] = el.value === "" ? null : (k === "experience_years" ? Number(el.value) : el.value);
      else data[k] = c[k] ?? null;
    }
    const b = e.target.querySelector("button[type=submit]"); b.disabled = true;
    try { await api("PUT", "/me/card", data); flash("Профиль сохранён"); render(); } catch (err) { flash(err.message, "error"); b.disabled = false; }
  } },
    staff ? f("headline", "Должность или специализация (видна ученикам)", { maxlength: 120, placeholder: "Например: Frontend-разработчик, преподаёт веб-разработку" }) : null,
    f("about", staff ? "О себе: опыт, как строите занятия" : "О себе", { type: "textarea", maxlength: 3000 }),
    staff ? h("div", { class: "grid g2" }, f("experience_years", "Стаж, лет", { type: "number", min: 0, max: 60 }), f("city", "Город", { maxlength: 80 })) : f("city", "Город", { maxlength: 80 }),
    staff ? f("education", "Образование", { maxlength: 300 }) : f("interests", "Интересы", { maxlength: 300, placeholder: "робототехника, шахматы, английский" }),
    h("div", {}, h("button", { class: "btn primary", type: "submit" }, icon("check"), "Сохранить профиль")));
  return h("section", { class: "card" }, h("h2", {}, icon("user"), staff ? "Публичный профиль" : "О себе"),
    staff ? h("p", { class: "muted small" }, "Эту карточку видят ученики и родители: на странице направления, в карточке курса и в вашем профиле с отзывами.") : null,
    h("div", { class: "profile-card" },
      h("div", { class: "stack center" }, photo,
        h("label", { class: "btn small" }, icon("camera"), c.avatar ? "Заменить фото" : "Загрузить фото", file),
        c.avatar ? btn("Удалить фото", { cls: "small ghost", onclick: (e) => act(e.currentTarget, async () => { await api("PUT", "/me/avatar", { image: null }); state.avatar = null; }, "Фото удалено") }) : null,
        h("span", { class: "hint" }, "JPG, PNG или WebP. Фото обрежется до квадрата."),
        staff && state.user ? btn("Как меня видят ученики", { href: "#/person/" + state.user.id, cls: "small ghost", icon: "eye" }) : null),
      form));
}
async function certificatesSection(p) {
  if (state.role !== "student" && state.role !== "parent") return null;
  let certs = [];
  if (state.role === "student") certs = await apiList("/student/diplomas").catch(() => []);
  else for (const k of (p.children || []).filter((x) => x.confirmed)) certs.push(...(await apiList(`/parent/children/${k.student_id}/certificates`).catch(() => [])).map((c) => ({ ...c, student: c.student || k.name })));
  return h("section", { class: "card" }, h("h2", {}, icon("award"), state.role === "parent" ? "Сертификаты детей" : "Мои сертификаты"),
    h("p", { class: "muted small" }, "Сертификат выдаётся автоматически после сдачи итогового теста курса. Его можно посмотреть, скачать в PDF (для печати) или PNG (для отправки в мессенджере)."),
    certs.length ? h("div", { class: "grid g3" }, certs.map(certCard)) : empty(state.role === "parent" ? "У детей пока нет сертификатов" : "Сертификатов пока нет — сдайте итоговый тест по курсу", "award"));
}
