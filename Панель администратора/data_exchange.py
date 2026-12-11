"""
Форматы обмена данными панели администратора: CSV и SQL.

Модуль только формирует и разбирает файлы, к базе данных не обращается.
Проверку прав, белый список таблиц, типы и ограничения выполняет СУБД
(fn_data_export и sp_data_import в 05_data_exchange.sql недели 8).

CSV:  UTF-8 с BOM, разделитель «;», первая строка — имена столбцов,
      пустая ячейка — NULL. При загрузке разделитель «;», «,» или
      табуляция определяется по строке заголовка, принимается и cp1251.
SQL:  BEGIN; INSERT INTO public.<таблица> (<столбцы>) VALUES (...); COMMIT;
      Файл выгрузки можно выполнить в psql. Загружаемый SQL-файл НЕ
      выполняется: он разбирается, допускаются только INSERT … VALUES в
      одну таблицу, BEGIN/START TRANSACTION/COMMIT, SET и комментарии.
      Любая другая инструкция (DROP, UPDATE, SELECT, вызовы функций,
      приведения типов «::») отклоняется — SQL-инъекция через файл
      невозможна.
"""
import csv
import io
import re
from datetime import datetime

MAX_ROWS = 10000
MAX_BYTES = 5 * 1024 * 1024
IDENT_RE = re.compile(r"^[a-z_][a-z0-9_]{0,62}$")


class FormatError(ValueError):
    """Ошибка формата файла — текст показывается пользователю."""


# ---------------------------------------------------------------------------
# Выгрузка
# ---------------------------------------------------------------------------
def to_csv(columns, rows):
    buf = io.StringIO()
    out = csv.writer(buf, delimiter=";", lineterminator="\r\n")
    out.writerow(columns)
    for r in rows:
        out.writerow(["" if r.get(c) is None else r[c] for c in columns])
    return "﻿" + buf.getvalue()


def sql_literal(value):
    if value is None:
        return "NULL"
    return "'" + str(value).replace("'", "''") + "'"


def to_sql(table, columns, rows, author=""):
    if not IDENT_RE.match(table) or not all(IDENT_RE.match(c) for c in columns):
        raise FormatError("Недопустимое имя таблицы или столбца")
    head = f"INSERT INTO public.{table} ({', '.join(columns)}) VALUES "
    lines = [
        f"-- Платформа онлайн-школы «Вектор»: выгрузка таблицы {table}, строк: {len(rows)}",
        f"-- Сформировано {datetime.now():%d.%m.%Y %H:%M:%S}" + (f", {author}" if author else ""),
        "-- Файл можно выполнить в psql или загрузить в панели администратора («Обмен данными»).",
        "SET client_encoding = 'UTF8';",
        "BEGIN;",
    ]
    lines += [head + "(" + ", ".join(sql_literal(r.get(c)) for c in columns) + ");" for r in rows]
    lines.append("COMMIT;")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# Загрузка: общие проверки
# ---------------------------------------------------------------------------
def decode(data):
    if len(data) > MAX_BYTES:
        raise FormatError(f"Файл больше {MAX_BYTES // (1024 * 1024)} МБ")
    if b"\x00" in data[:4096]:
        raise FormatError("Файл не текстовый (похоже на двоичный формат, например копию pg_dump)")
    try:
        return data.decode("utf-8-sig")
    except UnicodeDecodeError:
        return data.decode("cp1251")


def _check_columns(columns, where):
    if not columns:
        raise FormatError(f"{where}: не указаны столбцы")
    bad = [c for c in columns if not IDENT_RE.match(c)]
    if bad:
        raise FormatError(f"{where}: недопустимое имя столбца «{bad[0]}»")
    if len(set(columns)) != len(columns):
        raise FormatError(f"{where}: столбцы повторяются")


def _check_count(rows):
    if not rows:
        raise FormatError("В файле нет строк данных")
    if len(rows) > MAX_ROWS:
        raise FormatError(f"За один раз можно загрузить не более {MAX_ROWS} строк (в файле {len(rows)})")


# ---------------------------------------------------------------------------
# Загрузка CSV
# ---------------------------------------------------------------------------
def parse_csv(data):
    text = decode(data)
    first = text.split("\n", 1)[0]
    delimiter = max((";", ",", "\t"), key=first.count)
    reader = csv.reader(io.StringIO(text), delimiter=delimiter)
    try:
        header = next(reader)
    except StopIteration:
        raise FormatError("Файл пустой") from None
    columns = [h.strip().lower() for h in header]
    _check_columns(columns, "Строка 1")
    rows = []
    for line_no, values in enumerate(reader, start=2):
        if not any(v.strip() for v in values):
            continue
        if len(values) != len(columns):
            raise FormatError(f"Строка {line_no}: {len(values)} значений вместо {len(columns)}")
        rows.append({c: (v if v != "" else None) for c, v in zip(columns, values)})
    _check_count(rows)
    return columns, rows


# ---------------------------------------------------------------------------
# Загрузка SQL: лексер и разбор только INSERT … VALUES
# ---------------------------------------------------------------------------
_TOKEN_RE = re.compile(r"""
    (?P<ws>\s+)
  | (?P<comment>--[^\n]*|/\*.*?\*/)
  | (?P<string>'(?:[^']|'')*')
  | (?P<number>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)
  | (?P<qident>"(?:[^"]|"")+")
  | (?P<word>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<punct>[(),;.=])
""", re.S | re.X)


def _tokens(text):
    pos, line = 0, 1
    while pos < len(text):
        m = _TOKEN_RE.match(text, pos)
        if not m:
            snippet = text[pos:pos + 20].split("\n")[0]
            raise FormatError(f"Строка {line}: недопустимый фрагмент «{snippet}» — "
                              "разрешены только INSERT INTO … VALUES (…)")
        kind, value = m.lastgroup, m.group()
        if kind not in ("ws", "comment"):
            yield kind, value, line
        line += value.count("\n")
        pos = m.end()


class _Stream:
    def __init__(self, text):
        self.items = list(_tokens(text))
        self.i = 0

    def peek(self):
        return self.items[self.i] if self.i < len(self.items) else (None, None, self.items[-1][2] if self.items else 1)

    def take(self):
        item = self.peek()
        self.i += 1
        return item

    def word(self, *expected):
        kind, value, line = self.take()
        if kind != "word" or value.upper() not in expected:
            raise FormatError(f"Строка {line}: ожидалось {' или '.join(expected)}, найдено «{value or 'конец файла'}»")
        return value.upper()

    def punct(self, expected):
        kind, value, line = self.take()
        if value != expected:
            raise FormatError(f"Строка {line}: ожидался символ «{expected}», найдено «{value or 'конец файла'}»")

    def ident(self):
        kind, value, line = self.take()
        if kind == "qident":
            value = value[1:-1].replace('""', '"')
        elif kind != "word":
            raise FormatError(f"Строка {line}: ожидалось имя, найдено «{value or 'конец файла'}»")
        return value.lower()


def _value(stream):
    kind, value, line = stream.take()
    if kind == "string":
        return value[1:-1].replace("''", "'")
    if kind == "number":
        return value
    if kind == "word" and value.upper() == "NULL":
        return None
    if kind == "word" and value.upper() in ("TRUE", "FALSE"):
        return value.lower()
    raise FormatError(f"Строка {line}: значение «{value or 'конец файла'}» недопустимо — "
                      "разрешены строки в кавычках, числа, TRUE, FALSE и NULL")


def parse_sql(data):
    text = decode(data)
    s = _Stream(text)
    table, columns, rows = None, None, []
    while s.peek()[0] is not None:
        kind, value, line = s.peek()
        if value == ";":
            s.take()
            continue
        word = value.upper() if kind == "word" else ""
        if word in ("BEGIN", "COMMIT", "START"):
            s.take()
            if word == "START":
                s.word("TRANSACTION")
            s.punct(";")
            continue
        if word == "SET":                       # SET client_encoding = 'UTF8'; из выгрузки
            s.take()
            name = s.ident()
            if name not in ("client_encoding", "standard_conforming_strings"):
                raise FormatError(f"Строка {line}: SET {name} не допускается")
            s.punct("=") if s.peek()[1] == "=" else s.word("TO")
            _value(s)
            s.punct(";")
            continue
        if word != "INSERT":
            raise FormatError(f"Строка {line}: инструкция «{value}» не допускается — "
                              "загружаются только INSERT INTO … VALUES (…)")
        s.take()
        s.word("INTO")
        name = s.ident()
        if s.peek()[1] == ".":
            if name != "public":
                raise FormatError(f"Строка {line}: допускается только схема public")
            s.take()
            name = s.ident()
        if not IDENT_RE.match(name):
            raise FormatError(f"Строка {line}: недопустимое имя таблицы «{name}»")
        s.punct("(")
        cols = [s.ident()]
        while s.peek()[1] == ",":
            s.take()
            cols.append(s.ident())
        s.punct(")")
        _check_columns(cols, f"Строка {line}")
        if table is None:
            table, columns = name, cols
        elif name != table:
            raise FormatError(f"Строка {line}: в одном файле допускается одна таблица ({table}), найдена {name}")
        elif cols != columns:
            raise FormatError(f"Строка {line}: набор столбцов отличается от первой инструкции INSERT")
        s.word("VALUES")
        while True:
            s.punct("(")
            values = [_value(s)]
            while s.peek()[1] == ",":
                s.take()
                values.append(_value(s))
            s.punct(")")
            if len(values) != len(cols):
                raise FormatError(f"Строка {line}: {len(values)} значений вместо {len(cols)}")
            rows.append(dict(zip(cols, values)))
            if len(rows) > MAX_ROWS:
                _check_count(rows)
            if s.peek()[1] != ",":
                break
            s.take()
        kind, value, line = s.peek()
        if value not in (";", None):
            raise FormatError(f"Строка {line}: после VALUES ожидалась «;», найдено «{value}» — "
                              "ON CONFLICT, RETURNING и подзапросы не допускаются")
    if table is None:
        raise FormatError("В файле нет инструкций INSERT")
    _check_count(rows)
    return table, columns, rows
