from docx import Document
from docx.enum.section import WD_ORIENT
from docx.enum.table import WD_CELL_VERTICAL_ALIGNMENT, WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor


OUTPUT = "Матрица_доступа_к_страницам.docx"
ROLES = ["Ученик", "Преподаватель", "Родитель / законный представитель", "Методист", "Администратор БД"]

ROWS = [
    ("Витрина / каталог курсов", [
        "+ Просмотр каталога и карточек курсов",
        "+ Просмотр каталога и назначенных курсов",
        "+ Выбор курса, просмотр цены, сроков и программы",
        "+ Создание, редактирование, публикация и архивирование курсов",
        "-",
    ]),
    ("Учебные планы / модули / уроки", [
        "+ Просмотр программы, модулей, уроков и доступных материалов",
        "+ Просмотр программы; ведение назначенных уроков и материалов",
        "+ Просмотр учебного плана ребёнка",
        "+ Создание и редактирование планов, модулей, уроков и критериев",
        "-",
    ]),
    ("Расписание", [
        "+ Просмотр своего расписания и ссылок на занятия",
        "+ Просмотр своих занятий; отметка проведения",
        "+ Просмотр расписания ребёнка",
        "+ Назначение, перенос и отмена занятий",
        "-",
    ]),
    ("Группы / набор / зачисления", [
        "+ Просмотр своей группы и статуса зачисления",
        "+ Просмотр назначенных групп и состава учеников",
        "+ Запись ребёнка на курс; просмотр статуса зачисления",
        "+ Формирование групп, управление набором и зачислениями",
        "-",
    ]),
    ("Ученики / личные дела", [
        "+ Просмотр и изменение разрешённых данных своего профиля",
        "+ Просмотр учебных данных учеников своих групп",
        "+ Просмотр профиля, прогресса и согласий своего ребёнка",
        "+ Просмотр учебных данных; ведение сведений, необходимых для обучения",
        "+ Управление учётными записями, доступом и архивом с аудитом",
    ]),
    ("Домашние задания / попытки / проверки", [
        "+ Просмотр заданий; отправка и повторная сдача; просмотр оценки и комментария",
        "+ Выдача и проверка заданий; оценка, комментарий и импорт оценок",
        "+ Просмотр заданий, результатов и комментариев ребёнка",
        "+ Настройка заданий, дедлайнов, критериев и контроль загрузки",
        "-",
    ]),
    ("КОР / допуски", [
        "+ Выполнение доступной КОР; просмотр результата",
        "+ Проверка КОР и выставление результата",
        "+ Просмотр допуска и результата ребёнка",
        "+ Формирование КОР и критериев; расчёт и открытие допуска",
        "-",
    ]),
    ("Сертификаты / публичная проверка", [
        "+ Просмотр и скачивание своих сертификатов; публичная проверка номера",
        "+ Просмотр сертификатов своих учеников; публичная проверка номера",
        "+ Просмотр и скачивание сертификатов ребёнка; публичная проверка номера",
        "+ Фиксация, выдача и отзыв сертификата; просмотр реестра",
        "+ Аудит и восстановление реестра; доступ к архиву",
    ]),
    ("Лояльность", [
        "+ Просмотр баланса и истории начислений",
        "-",
        "+ Просмотр баланса ребёнка",
        "+ Просмотр баланса; начисление баллов после сертификации",
        "-",
    ]),
    ("Преподаватели / загрузка", [
        "-",
        "+ Просмотр и изменение разрешённых данных своего профиля и нагрузки",
        "-",
        "+ Загрузка, назначение, просмотр нагрузки и архивирование преподавателей",
        "+ Управление учётными записями, ролями и архивом преподавателей",
    ]),
    ("Биллинг: заказы / платежи / возвраты", [
        "-",
        "-",
        "+ Создание и оплата заказа; просмотр квитанций; запрос возврата",
        "+ Просмотр статуса оплаты для управления обучением",
        "+ Контроль целостности, импорт выписок, аудит и восстановление данных",
    ]),
    ("Коммуникации", [
        "+ Вопросы преподавателю и личная связь по заданиям",
        "+ Ответы ученикам и родителям; связь по заданиям",
        "+ Связь с преподавателем по обучению ребёнка",
        "+ Просмотр служебных обращений в пределах учебного процесса",
        "+ Аудит сообщений по регламенту безопасности",
    ]),
    ("Отчёты / дашборды", [
        "+ Просмотр личного прогресса, оценок и посещаемости",
        "+ Просмотр успеваемости, посещаемости и загрузки проверок своих групп",
        "+ Просмотр прогресса, оценок и посещаемости ребёнка",
        "+ Учебная аналитика, воронка, успеваемость, дедлайны; экспорт CSV/PNG",
        "+ Технические отчёты, аудит, медленные запросы и состояние БД",
    ]),
    ("Админка: пользователи / роли / настройки / логи / бэкапы / архив", [
        "-",
        "-",
        "-",
        "+ Просмотр учебного архива завершённых курсов",
        "+ Пользователи и роли; политика доступа; логи и аудит; бэкапы и restore; архивирование; шифрование; мониторинг БД",
    ]),
]


def shade(cell, fill):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = tc_pr.find(qn("w:shd"))
    if shd is None:
        shd = OxmlElement("w:shd")
        tc_pr.append(shd)
    shd.set(qn("w:fill"), fill)


def set_cell_margins(cell, value=80):
    tc_pr = cell._tc.get_or_add_tcPr()
    tc_mar = tc_pr.first_child_found_in("w:tcMar")
    if tc_mar is None:
        tc_mar = OxmlElement("w:tcMar")
        tc_pr.append(tc_mar)
    for edge in ("top", "start", "bottom", "end"):
        node = tc_mar.find(qn(f"w:{edge}"))
        if node is None:
            node = OxmlElement(f"w:{edge}")
            tc_mar.append(node)
        node.set(qn("w:w"), str(value))
        node.set(qn("w:type"), "dxa")


def set_repeat_table_header(row):
    tr_pr = row._tr.get_or_add_trPr()
    tbl_header = OxmlElement("w:tblHeader")
    tbl_header.set(qn("w:val"), "true")
    tr_pr.append(tbl_header)


def set_text(cell, text, bold=False, color=None, align=WD_ALIGN_PARAGRAPH.LEFT):
    cell.text = ""
    paragraph = cell.paragraphs[0]
    paragraph.alignment = align
    paragraph.paragraph_format.space_after = Pt(0)
    paragraph.paragraph_format.line_spacing = 1.0
    run = paragraph.add_run(text)
    run.bold = bold
    run.font.name = "Times New Roman"
    run.font.size = Pt(14)
    run._element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")
    if color:
        run.font.color.rgb = RGBColor(*color)


doc = Document()
section = doc.sections[0]
section.orientation = WD_ORIENT.LANDSCAPE
section.page_width, section.page_height = section.page_height, section.page_width
section.top_margin = Cm(1.2)
section.bottom_margin = Cm(1.2)
section.left_margin = Cm(1.2)
section.right_margin = Cm(1.2)

normal = doc.styles["Normal"]
normal.font.name = "Times New Roman"
normal.font.size = Pt(14)
normal._element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")

title = doc.add_paragraph()
title.alignment = WD_ALIGN_PARAGRAPH.CENTER
title.paragraph_format.space_after = Pt(8)
title_run = title.add_run("Матрица доступа ролей к страницам приложения")
title_run.bold = True
title_run.font.name = "Times New Roman"
title_run.font.size = Pt(14)
title_run._element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")

note = doc.add_paragraph()
note.alignment = WD_ALIGN_PARAGRAPH.CENTER
note.paragraph_format.space_after = Pt(10)
note_run = note.add_run("«+» — роль имеет доступ к странице; «-» — доступ отсутствует.")
note_run.italic = True
note_run.font.name = "Times New Roman"
note_run.font.size = Pt(14)
note_run._element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")

table = doc.add_table(rows=1, cols=6)
table.style = "Table Grid"
table.alignment = WD_TABLE_ALIGNMENT.CENTER
table.autofit = False

headers = ["Страница"] + ROLES
widths = [Cm(4.1), Cm(4.2), Cm(4.5), Cm(4.6), Cm(4.5), Cm(4.6)]
header = table.rows[0]
set_repeat_table_header(header)
for i, text in enumerate(headers):
    cell = header.cells[i]
    cell.width = widths[i]
    cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
    shade(cell, "1F4E78")
    set_cell_margins(cell)
    set_text(cell, text, bold=True, color=(255, 255, 255), align=WD_ALIGN_PARAGRAPH.CENTER)

for row_index, (page, access) in enumerate(ROWS):
    row = table.add_row()
    for i, cell in enumerate(row.cells):
        cell.width = widths[i]
        cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
        set_cell_margins(cell)
    shade(row.cells[0], "D9EAF7")
    set_text(row.cells[0], page, bold=True)
    for i, text in enumerate(access, start=1):
        if text == "-":
            shade(row.cells[i], "F2F2F2")
            set_text(row.cells[i], text, bold=True, color=(128, 0, 0), align=WD_ALIGN_PARAGRAPH.CENTER)
        else:
            if row_index % 2 == 1:
                shade(row.cells[i], "F7FBFE")
            set_text(row.cells[i], text, color=(0, 97, 0))

doc.save(OUTPUT)
print(OUTPUT)
