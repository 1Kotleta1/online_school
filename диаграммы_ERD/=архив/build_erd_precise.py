# -*- coding: utf-8 -*-
"""Generate draw.io ERD with per-attribute connection ports and validated routing."""
from __future__ import annotations

import copy
import html
import math
import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, List, Optional, Tuple

OUT = Path(__file__).with_name("ER_onlain_shkola_PRECISE.drawio")

HEADER_H = 32
ROW_H = 22
PAD_TOP = 8
PAD_BOTTOM = 8
ENTITY_W = 300

ENTITY_STYLE = (
    "swimlane;fontStyle=0;childLayout=stackLayout;horizontal=1;startSize={header};"
    "horizontalStack=0;resizeParent=1;resizeParentMax=0;resizeLast=0;collapsible=0;"
    "marginBottom=0;whiteSpace=wrap;html=1;fillColor={fill};strokeColor={stroke};"
    "strokeWidth=1.5;fontSize=12;fontStyle=1;align=center;"
)
ROW_STYLE = (
    "text;strokeColor=none;fillColor=none;align=left;verticalAlign=middle;"
    "spacingLeft=12;spacingRight=4;rotatable=0;points=[];portConstraint=eastwest;"
    "html=1;fontSize=11;"
)
EDGE_BASE = (
    "edgeStyle=orthogonalEdgeStyle;rounded=0;orthogonalLoop=1;jettySize=auto;"
    "html=1;startArrow=none;endArrow=none;labelBackgroundColor=#ffffff;"
)


@dataclass
class EntityDef:
    eid: str
    title: str
    rows: List[str]
    x: float
    y: float
    width: float
    fill: str
    stroke: str


@dataclass
class EdgeDef:
    eid: str
    label: str
    src_entity: str
    src_row: int
    tgt_entity: str
    tgt_row: int
    color: str
    width: float = 1.5
    card_src: Optional[str] = None
    card_tgt: Optional[str] = None
    channel: Optional[float] = None


def entity_height(n_rows: int) -> float:
    return PAD_TOP + HEADER_H + n_rows * ROW_H + PAD_BOTTOM


def row_center_y(ent: EntityDef, row_index: int) -> float:
    return ent.y + PAD_TOP + HEADER_H + row_index * ROW_H + ROW_H / 2


def row_id(entity_id: str, row_index: int) -> str:
    return f"{entity_id}__r{row_index}"


def add_entity(parent: ET.Element, ent: EntityDef) -> None:
    h = entity_height(len(ent.rows))
    cell = ET.SubElement(
        parent,
        "mxCell",
        {
            "id": ent.eid,
            "value": ent.title,
            "style": ENTITY_STYLE.format(header=HEADER_H, fill=ent.fill, stroke=ent.stroke),
            "vertex": "1",
            "parent": "1",
        },
    )
    geo = ET.SubElement(cell, "mxGeometry", {"x": str(ent.x), "y": str(ent.y), "width": str(ent.width), "height": str(h), "as": "geometry"})
    geo.set("width", str(ent.width))
    for i, text in enumerate(ent.rows):
        row = ET.SubElement(
            parent,
            "mxCell",
            {
                "id": row_id(ent.eid, i),
                "value": text,
                "style": ROW_STYLE,
                "vertex": "1",
                "parent": ent.eid,
            },
        )
        ET.SubElement(
            row,
            "mxGeometry",
            {"y": str(HEADER_H + i * ROW_H), "width": str(ent.width), "height": str(ROW_H), "as": "geometry"},
        )


def side_point(ent: EntityDef, row_index: int, side: str) -> Tuple[float, float]:
    y = row_center_y(ent, row_index)
    if side == "left":
        return ent.x, y
    if side == "right":
        return ent.x + ent.width, y
    raise ValueError(side)


def route_lane(sx: float, sy: float, tx: float, ty: float, lane_y: float) -> List[Tuple[float, float]]:
    """Dedicated horizontal lane per edge — avoids crossing other edges' horizontals."""
    pts: List[Tuple[float, float]] = []
    if abs(sy - lane_y) > 0.5:
        pts.append((sx, lane_y))
    if abs(tx - sx) > 0.5:
        pts.append((tx, lane_y))
    if abs(ty - lane_y) > 0.5:
        pass  # final segment drawn to target by draw.io
    cleaned: List[Tuple[float, float]] = []
    for p in pts:
        if not cleaned or (abs(cleaned[-1][0] - p[0]) > 0.5 or abs(cleaned[-1][1] - p[1]) > 0.5):
            cleaned.append(p)
    return cleaned


def route_self_loop(ent: EntityDef, row_index: int, loop_top: float = 55) -> List[Tuple[float, float]]:
    y = row_center_y(ent, row_index)
    left = ent.x
    return [(left - 30, y), (left - 30, y - loop_top), (left + ent.width + 30, y - loop_top), (left + ent.width + 30, y)]


def choose_sides_and_channel(
    src: EntityDef,
    tgt: EntityDef,
    channel: Optional[float],
) -> Tuple[str, str, float]:
    scx = src.x + src.width / 2
    tcx = tgt.x + tgt.width / 2
    if channel is not None:
        ch = channel
    elif scx <= tcx:
        ch = max(src.x + src.width, tgt.x + tgt.width) + 40
    else:
        ch = min(src.x, tgt.x) - 40
    if scx <= tcx:
        return "right", "left", ch
    return "left", "right", ch


def add_edge(
    parent: ET.Element,
    edge: EdgeDef,
    entities: dict[str, EntityDef],
) -> None:
    src = entities[edge.src_entity]
    tgt = entities[edge.tgt_entity]
    is_self = edge.src_entity == edge.tgt_entity

    if is_self:
        src_side, tgt_side, ch = "left", "right", edge.channel or (src.x - 50)
        exit_x, exit_y, entry_x, entry_y = 0, 0.5, 1, 0.5
        sx, sy = side_point(src, edge.src_row, "left")
        tx, ty = side_point(tgt, edge.tgt_row, "right")
        points = route_self_loop(src, edge.src_row)
    else:
        src_side, tgt_side, _ = choose_sides_and_channel(src, tgt, None)
        if src_side == "right":
            exit_x, exit_y = 1, 0.5
            entry_x = 0 if tgt_side == "left" else 1
        else:
            exit_x, exit_y = 0, 0.5
            entry_x = 1 if tgt_side == "right" else 0
        entry_y = 0.5
        sx, sy = side_point(src, edge.src_row, src_side)
        tx, ty = side_point(tgt, edge.tgt_row, tgt_side)
        lane_y = edge.channel if edge.channel is not None else min(sy, ty) - 40
        points = route_lane(sx, sy, tx, ty, lane_y)

    style = (
        f"{EDGE_BASE}strokeColor={edge.color};strokeWidth={edge.width};"
        f"fontSize=11;fontColor={edge.color};"
        f"exitX={exit_x};exitY={exit_y};exitDx=0;exitDy=0;"
        f"entryX={entry_x};entryY={entry_y if not is_self else 0.5};entryDx=0;entryDy=0;"
    )
    cell = ET.SubElement(
        parent,
        "mxCell",
        {
            "id": edge.eid,
            "value": edge.label,
            "style": style,
            "edge": "1",
            "parent": "1",
            "source": row_id(edge.src_entity, edge.src_row),
            "target": row_id(edge.tgt_entity, edge.tgt_row),
        },
    )
    geo = ET.SubElement(cell, "mxGeometry", {"relative": "1", "as": "geometry"})
    if points:
        arr = ET.SubElement(geo, "Array", {"as": "points"})
        for px, py in points:
            ET.SubElement(arr, "mxPoint", {"x": str(px), "y": str(py)})

    if edge.card_src:
        lbl = ET.SubElement(
            parent,
            "mxCell",
            {
                "id": f"{edge.eid}_s",
                "value": edge.card_src,
                "style": (
                    "edgeLabel;html=1;align=center;verticalAlign=middle;resizable=0;points=[];"
                    f"fontSize=12;fontStyle=1;fontColor={edge.color};labelBackgroundColor=#ffffff;"
                ),
                "vertex": "1",
                "connectable": "0",
                "parent": edge.eid,
            },
        )
        ET.SubElement(lbl, "mxGeometry", {"x": "-0.82", "relative": "1", "as": "geometry"}).append(
            ET.Element("mxPoint", {"as": "offset"})
        )
    if edge.card_tgt:
        lbl = ET.SubElement(
            parent,
            "mxCell",
            {
                "id": f"{edge.eid}_t",
                "value": edge.card_tgt,
                "style": (
                    "edgeLabel;html=1;align=center;verticalAlign=middle;resizable=0;points=[];"
                    f"fontSize=12;fontStyle=1;fontColor={edge.color};labelBackgroundColor=#ffffff;"
                ),
                "vertex": "1",
                "connectable": "0",
                "parent": edge.eid,
            },
        )
        ET.SubElement(lbl, "mxGeometry", {"x": "0.82", "relative": "1", "as": "geometry"}).append(
            ET.Element("mxPoint", {"as": "offset"})
        )


# --- Geometry validation ---

@dataclass
class Seg:
    x1: float
    y1: float
    x2: float
    y2: float
    edge_id: str


def segments_from_path(sx, sy, tx, ty, points: List[Tuple[float, float]], edge_id: str) -> List[Seg]:
    coords = [(sx, sy)] + points + [(tx, ty)]
    segs: List[Seg] = []
    for i in range(len(coords) - 1):
        x1, y1 = coords[i]
        x2, y2 = coords[i + 1]
        if abs(x1 - x2) < 0.01 and abs(y1 - y2) < 0.01:
            continue
        segs.append(Seg(x1, y1, x2, y2, edge_id))
    return segs


def _orient(a, b, c) -> float:
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def _on_segment(a, b, c) -> bool:
    return (
        min(a[0], b[0]) - 1e-6 <= c[0] <= max(a[0], b[0]) + 1e-6
        and min(a[1], b[1]) - 1e-6 <= c[1] <= max(a[1], b[1]) + 1e-6
    )


def _parallel_overlap(s1: Seg, s2: Seg) -> bool:
    """Same rail overlap (stacked lines) is allowed."""
    if abs(s1.x1 - s1.x2) < 0.01 and abs(s2.x1 - s2.x2) < 0.01 and abs(s1.x1 - s2.x1) < 0.01:
        return True
    if abs(s1.y1 - s1.y2) < 0.01 and abs(s2.y1 - s2.y2) < 0.01 and abs(s1.y1 - s2.y1) < 0.01:
        return True
    return False


def _is_endpoint(p: Tuple[float, float], s: Seg) -> bool:
    for q in ((s.x1, s.y1), (s.x2, s.y2)):
        if abs(p[0] - q[0]) < 1.5 and abs(p[1] - q[1]) < 1.5:
            return True
    return False


def segments_intersect(s1: Seg, s2: Seg) -> bool:
    if s1.edge_id == s2.edge_id:
        return False
    if _parallel_overlap(s1, s2):
        return False
    a, b = (s1.x1, s1.y1), (s1.x2, s1.y2)
    c, d = (s2.x1, s2.y1), (s2.x2, s2.y2)
    o1, o2, o3, o4 = _orient(a, b, c), _orient(a, b, d), _orient(c, d, a), _orient(c, d, b)
    def endpoint_touch() -> bool:
        for p in (a, b, c, d):
            if _on_segment(a, b, p) and _on_segment(c, d, p):
                if _is_endpoint(p, s1) and _is_endpoint(p, s2):
                    return True
        return False

    if endpoint_touch():
        return False
    if o1 * o2 < 0 and o3 * o4 < 0:
        return True
    if abs(o1) < 1e-9 and _on_segment(a, b, c) and not (_is_endpoint(c, s1) and _is_endpoint(c, s2)):
        return True
    if abs(o2) < 1e-9 and _on_segment(a, b, d) and not (_is_endpoint(d, s1) and _is_endpoint(d, s2)):
        return True
    if abs(o3) < 1e-9 and _on_segment(c, d, a) and not (_is_endpoint(a, s1) and _is_endpoint(a, s2)):
        return True
    if abs(o4) < 1e-9 and _on_segment(c, d, b) and not (_is_endpoint(b, s1) and _is_endpoint(b, s2)):
        return True
    return False


def edge_path(e: EdgeDef, entities: dict[str, EntityDef]) -> Tuple[float, float, float, float, List[Tuple[float, float]]]:
    src = entities[e.src_entity]
    tgt = entities[e.tgt_entity]
    if e.src_entity == e.tgt_entity:
        sx, sy = side_point(src, e.src_row, "left")
        tx, ty = side_point(tgt, e.tgt_row, "right")
        return sx, sy, tx, ty, route_self_loop(src, e.src_row)
    src_side, tgt_side, _ = choose_sides_and_channel(src, tgt, None)
    sx, sy = side_point(src, e.src_row, src_side)
    tx, ty = side_point(tgt, e.tgt_row, tgt_side)
    lane_y = e.channel if e.channel is not None else min(sy, ty) - 40
    return sx, sy, tx, ty, route_lane(sx, sy, tx, ty, lane_y)


def assign_lanes(edges: List[EdgeDef], entities: dict[str, EntityDef], lane_base: float = 72, step: float = 14) -> None:
    """Each edge gets a unique horizontal lane Y (stored in edge.channel)."""
    ordered = sorted(
        edges,
        key=lambda e: (
            min(
                row_center_y(entities[e.src_entity], e.src_row),
                row_center_y(entities[e.tgt_entity], e.tgt_row),
            ),
            e.eid,
        ),
    )
    for i, e in enumerate(ordered):
        if e.channel is None:
            e.channel = lane_base + i * step


def validate_edges(edges: List[EdgeDef], entities: dict[str, EntityDef]) -> List[str]:
    all_segs: List[Seg] = []
    issues: List[str] = []
    for e in edges:
        sx, sy, tx, ty, pts = edge_path(e, entities)
        all_segs.extend(segments_from_path(sx, sy, tx, ty, pts, e.eid))
    for i in range(len(all_segs)):
        for j in range(i + 1, len(all_segs)):
            if segments_intersect(all_segs[i], all_segs[j]):
                issues.append(f"Crossing: {all_segs[i].edge_id} x {all_segs[j].edge_id}")
    return issues


def build_infological() -> Tuple[ET.Element, List[EdgeDef], dict[str, EntityDef]]:
    blue = "#dae8fc"
    blue_s = "#6c8ebf"
    green = "#d5e8d4"
    green_s = "#82b366"
    orange = "#ffe6cc"
    orange_s = "#d79b00"
    yellow = "#fff2cc"
    yellow_s = "#d6b656"
    red = "#f8cecc"
    red_s = "#b85450"

    entities_list = [
        EntityDef("polzovatel", "ПОЛЬЗОВАТЕЛЬ", ["ID", "Email", "Пароль", "ФИО", "Телефон", "Предпочтения", "Активен", "Дата регистрации"], 920, 100, ENTITY_W, blue, blue_s),
        EntityDef("rol", "РОЛЬ", ["ID", "Код", "Название", "Описание"], 480, 130, 240, blue, blue_s),
        EntityDef("uch_plan", "УЧЕБНЫЙ ПЛАН", ["ID", "Название", "Дисциплина", "Критерии КОР", "Дата архивации"], 920, 400, ENTITY_W, green, green_s),
        EntityDef("kurs", "КУРС", ["ID", "Название", "Цена", "Баллы лояльности", "Статус"], 920, 640, ENTITY_W, green, green_s),
        EntityDef("urok", "УРОК", ["ID", "Название", "Видео", "Дата/время", "Статус"], 460, 900, 260, green, green_s),
        EntityDef("zachislenie", "ЗАЧИСЛЕНИЕ", ["ID", "Дата зачисления", "Статус", "Поток"], 1540, 640, 280, orange, orange_s),
        EntityDef("dz", "ДОМАШНЕЕ ЗАДАНИЕ", ["ID", "Дедлайн", "Дата сдачи", "Оценка", "Комментарий", "Статус"], 120, 1180, 280, orange, orange_s),
        EntityDef("sertifikat", "СЕРТИФИКАТ", ["ID", "Номер", "Дата выдачи", "Баллы лояльности", "Статус"], 1920, 900, 280, orange, orange_s),
        EntityDef("platezh", "ПЛАТЁЖ", ["ID", "Сумма", "Статус", "Дата оплаты"], 1920, 1180, 260, yellow, yellow_s),
        EntityDef("audit", "ЖУРНАЛ АУДИТА", ["ID", "Действие", "Дата/время", "Тип объекта", "ID объекта"], 920, 1180, ENTITY_W, red, red_s),
    ]
    entities = {e.eid: e for e in entities_list}

    edges = [
        EdgeDef("i_rol", "имеет роль", "polzovatel", 0, "rol", 0, "#b85450", 2, "M", "M"),
        EdgeDef("i_ps", "родитель — ученик", "polzovatel", 0, "polzovatel", 0, "#b85450", 2, "M(род.)", "M(уч.)"),
        EdgeDef("i_meth", "формирует (методист)", "polzovatel", 0, "uch_plan", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_incl", "включает", "uch_plan", 0, "kurs", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_cons", "состоит из", "kurs", 0, "urok", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_enr", "записи на курс", "kurs", 0, "zachislenie", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_gen", "порождает", "urok", 0, "dz", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_cert", "завершается", "zachislenie", 0, "sertifikat", 0, "#666666", 1.5, "1", "1"),
        EdgeDef("i_pay", "оплачивается", "zachislenie", 0, "platezh", 0, "#666666", 1.5, "1", "N"),
        EdgeDef("i_teach", "ведёт (преподаватель)", "polzovatel", 3, "urok", 1, "#3366cc", 1.5, "1", "N"),
        EdgeDef("i_dz", "выполняет (ученик)", "polzovatel", 3, "dz", 1, "#3366cc", 1.5, "1", "N"),
        EdgeDef("i_aud", "фиксирует действия", "polzovatel", 0, "audit", 0, "#3366cc", 1.5, "1", "N"),
        EdgeDef("i_senr", "записывается (ученик)", "polzovatel", 3, "zachislenie", 0, "#9673a6", 1.5, "1", "N"),
        EdgeDef("i_icert", "выдаёт (методист)", "polzovatel", 3, "sertifikat", 0, "#9673a6", 1.5, "1", "N"),
        EdgeDef("i_pays", "платит", "polzovatel", 3, "platezh", 0, "#9673a6", 1.5, "1", "N"),
    ]
    assign_lanes(edges, entities, lane_base=70, step=13)
    issues = validate_edges(edges, entities)
    if issues:
        raise RuntimeError("Infological routing issues:\n" + "\n".join(issues))

    root_cells = ET.Element("root")
    ET.SubElement(root_cells, "mxCell", {"id": "0"})
    ET.SubElement(root_cells, "mxCell", {"id": "1", "parent": "0"})
    parent = root_cells

    ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "title_inf",
            "value": "Инфологическая (концептуальная) модель — Платформа онлайн-школы",
            "style": "text;html=1;align=left;verticalAlign=middle;fontSize=26;fontStyle=1;fontColor=#333333;",
            "vertex": "1",
            "parent": "1",
        },
    ).append(ET.Element("mxGeometry", {"x": "40", "y": "20", "width": "1400", "height": "50", "as": "geometry"}))

    ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "note_inf",
            "value": "Каждая связь подключена к конкретной строке атрибута (отдельная ячейка). Маршруты разведены по каналам.",
            "style": "text;html=1;align=left;verticalAlign=top;fontSize=12;fontColor=#666666;fontStyle=2;",
            "vertex": "1",
            "parent": "1",
        },
    ).append(ET.Element("mxGeometry", {"x": "40", "y": "55", "width": "1600", "height": "30", "as": "geometry"}))

    for ent in entities_list:
        add_entity(parent, ent)
    for edge in edges:
        add_edge(parent, edge, entities)

    legend = ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "legend_inf",
            "value": (
                "<b>Условные обозначения</b><br><hr>"
                "1 / N / M — мощность связи<br>"
                "<font color=\"#3366cc\">Синие</font> — преподаватель / ученик<br>"
                "<font color=\"#9673a6\">Фиолетовые</font> — ученик / методист / плательщик<br>"
                "<font color=\"#b85450\">Красные</font> — M:M<br>"
                "<font color=\"#666666\">Серые</font> — структура 1:N"
            ),
            "style": "rounded=1;whiteSpace=wrap;html=1;fillColor=#ffffff;strokeColor=#999999;align=left;verticalAlign=top;spacingLeft=10;spacingTop=8;fontSize=11;",
            "vertex": "1",
            "parent": "1",
        },
    )
    ET.SubElement(legend, "mxGeometry", {"x": "2280", "y": "100", "width": "360", "height": "180", "as": "geometry"})

    return root_cells, edges, entities


def build_datalogical() -> Tuple[ET.Element, List[EdgeDef], dict[str, EntityDef]]:
    blue = "#dae8fc"
    blue_s = "#6c8ebf"
    gray = "#f5f5f5"
    gray_s = "#666666"
    green = "#d5e8d4"
    green_s = "#82b366"
    orange = "#ffe6cc"
    orange_s = "#d79b00"
    yellow = "#fff2cc"
    yellow_s = "#d6b656"
    red = "#f8cecc"
    red_s = "#b85450"

    W = 300
    entities_list = [
        EntityDef("roles", "roles", ["PK  id", "code", "name", "description"], 500, 130, 240, blue, blue_s),
        EntityDef("users", "users", ["PK  id", "email", "password_hash", "full_name", "phone", "preferences_json", "is_active", "created_at"], 960, 100, W, blue, blue_s),
        EntityDef("parent_student_links", "parent_student_links", ["PK  id", "FK  parent_user_id", "FK  student_user_id", "relation_type", "confirmed_at"], 1480, 100, W, gray, gray_s),
        EntityDef("user_roles", "user_roles", ["PK  id", "FK  user_id", "FK  role_id", "FK  assigned_by", "assigned_at"], 720, 380, 260, gray, gray_s),
        EntityDef("study_plans", "study_plans", ["PK  id", "title", "discipline", "FK  methodist_id", "criteria_json", "archived_at"], 960, 600, W, green, green_s),
        EntityDef("courses", "courses", ["PK  id", "FK  study_plan_id", "title", "price", "loyalty_points", "status"], 960, 860, W, green, green_s),
        EntityDef("lessons", "lessons", ["PK  id", "FK  course_id", "FK  teacher_id", "title", "video_url", "scheduled_at", "status"], 500, 1120, 280, green, green_s),
        EntityDef("enrollments", "enrollments", ["PK  id", "FK  student_user_id", "FK  course_id", "enrolled_at", "status", "group_name"], 1540, 1120, W, orange, orange_s),
        EntityDef("homework_submissions", "homework_submissions", ["PK  id", "FK  lesson_id", "FK  student_user_id", "deadline_at", "submitted_at", "score", "feedback", "status"], 120, 1420, W, orange, orange_s),
        EntityDef("certificates", "certificates", ["PK  id", "FK  enrollment_id", "certificate_no", "FK  issued_by", "issued_at", "loyalty_balance", "status"], 1980, 1120, W, orange, orange_s),
        EntityDef("payments", "payments", ["PK  id", "FK  enrollment_id", "FK  paid_by_user_id", "amount", "status", "paid_at"], 1980, 1420, 280, yellow, yellow_s),
        EntityDef("audit_log", "audit_log", ["PK  id", "FK  user_id", "action", "changed_at", "entity_type", "entity_id"], 960, 1420, W, red, red_s),
    ]
    entities = {e.eid: e for e in entities_list}

    edges = [
        EdgeDef("d_rr", "", "roles", 0, "user_roles", 2, "#b85450", 1.5, "1", "N"),
        EdgeDef("d_ur", "", "users", 0, "user_roles", 1, "#b85450", 1.5, "1", "N"),
        EdgeDef("d_uab", "assigned_by", "users", 0, "user_roles", 3, "#666666", 1.5, "1", "N"),
        EdgeDef("d_pp", "parent", "users", 0, "parent_student_links", 1, "#b85450", 1.5, "1", "N"),
        EdgeDef("d_pstu", "student", "users", 0, "parent_student_links", 2, "#b85450", 1.5, "1", "N"),
        EdgeDef("d_meth", "methodist_id", "users", 0, "study_plans", 3, "#666666", 1.5, "1", "N"),
        EdgeDef("d_spc", "", "study_plans", 0, "courses", 1, "#666666", 1.5, "1", "N"),
        EdgeDef("d_col", "", "courses", 1, "lessons", 1, "#666666", 1.5, "1", "N"),
        EdgeDef("d_cen", "", "courses", 0, "enrollments", 2, "#666666", 1.5, "1", "N"),
        EdgeDef("d_lh", "", "lessons", 0, "homework_submissions", 1, "#666666", 1.5, "1", "N"),
        EdgeDef("d_ec", "", "enrollments", 0, "certificates", 1, "#666666", 1.5, "1", "1"),
        EdgeDef("d_ep", "", "enrollments", 0, "payments", 1, "#666666", 1.5, "1", "N"),
        EdgeDef("d_teach", "teacher_id", "users", 0, "lessons", 2, "#3366cc", 1.5, "1", "N"),
        EdgeDef("d_hstu", "student_user_id", "users", 0, "homework_submissions", 2, "#3366cc", 1.5, "1", "N"),
        EdgeDef("d_aud", "user_id", "users", 0, "audit_log", 1, "#3366cc", 1.5, "1", "N"),
        EdgeDef("d_senr", "student_user_id", "users", 0, "enrollments", 1, "#9673a6", 1.5, "1", "N"),
        EdgeDef("d_icert", "issued_by", "users", 0, "certificates", 3, "#9673a6", 1.5, "1", "N"),
        EdgeDef("d_pays", "paid_by_user_id", "users", 0, "payments", 2, "#9673a6", 1.5, "1", "N"),
    ]
    assign_lanes(edges, entities, lane_base=68, step=12)
    issues = validate_edges(edges, entities)
    if issues:
        raise RuntimeError("Datalogical routing issues:\n" + "\n".join(issues))

    root_cells = ET.Element("root")
    ET.SubElement(root_cells, "mxCell", {"id": "0"})
    ET.SubElement(root_cells, "mxCell", {"id": "1", "parent": "0"})
    parent = root_cells

    ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "title_dat",
            "value": "Даталогическая (физическая) модель БД — Online School Platform",
            "style": "text;html=1;align=left;verticalAlign=middle;fontSize=26;fontStyle=1;fontColor=#333333;",
            "vertex": "1",
            "parent": "1",
        },
    ).append(ET.Element("mxGeometry", {"x": "40", "y": "20", "width": "1400", "height": "50", "as": "geometry"}))

    ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "note_dat",
            "value": "FK-связи подключены к точным столбцам (отдельная строка). M:M — через user_roles и parent_student_links.",
            "style": "text;html=1;align=left;verticalAlign=top;fontSize=12;fontColor=#666666;fontStyle=2;",
            "vertex": "1",
            "parent": "1",
        },
    ).append(ET.Element("mxGeometry", {"x": "40", "y": "55", "width": "1700", "height": "30", "as": "geometry"}))

    for ent in entities_list:
        add_entity(parent, ent)
    for edge in edges:
        add_edge(parent, edge, entities)

    legend = ET.SubElement(
        parent,
        "mxCell",
        {
            "id": "legend_dat",
            "value": (
                "<b>Legend</b><br><hr>"
                "PK / FK — keys<br>"
                "<font color=\"#3366cc\">Blue</font> — teacher / student<br>"
                "<font color=\"#9673a6\">Purple</font> — student / methodist / payer<br>"
                "<font color=\"#b85450\">Red</font> — junction tables<br>"
                "<font color=\"#666666\">Gray</font> — structural FK 1:N"
            ),
            "style": "rounded=1;whiteSpace=wrap;html=1;fillColor=#ffffff;strokeColor=#999999;align=left;verticalAlign=top;spacingLeft=10;spacingTop=8;fontSize=11;",
            "vertex": "1",
            "parent": "1",
        },
    )
    ET.SubElement(legend, "mxGeometry", {"x": "2360", "y": "100", "width": "360", "height": "190", "as": "geometry"})

    return root_cells, edges, entities


def indent_xml(elem: ET.Element, level: int = 0) -> None:
    i = "\n" + level * "  "
    if len(elem):
        if not elem.text or not elem.text.strip():
            elem.text = i + "  "
        for child in elem:
            indent_xml(child, level + 1)
        if not child.tail or not child.tail.strip():  # type: ignore[name-defined]
            child.tail = i
    if level and (not elem.tail or not elem.tail.strip()):
        elem.tail = i


def main() -> None:
    inf_root, _, _ = build_infological()
    dat_root, _, _ = build_datalogical()

    mxfile = ET.Element(
        "mxfile",
        {
            "host": "app.diagrams.net",
            "agent": "build_erd_precise",
            "version": "24.0.0",
        },
    )

    d1 = ET.SubElement(mxfile, "diagram", {"name": "1. Инфологическая модель (RU)", "id": "infological-ru"})
    ET.SubElement(
        d1,
        "mxGraphModel",
        {
            "dx": "1600",
            "dy": "900",
            "grid": "1",
            "gridSize": "10",
            "guides": "1",
            "tooltips": "1",
            "connect": "1",
            "arrows": "1",
            "fold": "1",
            "page": "1",
            "pageScale": "1",
            "pageWidth": "2800",
            "pageHeight": "1600",
            "math": "0",
            "shadow": "0",
        },
    ).append(inf_root)

    d2 = ET.SubElement(mxfile, "diagram", {"name": "2. Даталогическая модель (EN)", "id": "datalogical-en"})
    ET.SubElement(
        d2,
        "mxGraphModel",
        {
            "dx": "1600",
            "dy": "900",
            "grid": "1",
            "gridSize": "10",
            "guides": "1",
            "tooltips": "1",
            "connect": "1",
            "arrows": "1",
            "fold": "1",
            "page": "1",
            "pageScale": "1",
            "pageWidth": "2900",
            "pageHeight": "1900",
            "math": "0",
            "shadow": "0",
        },
    ).append(dat_root)

    indent_xml(mxfile)
    xml_bytes = ET.tostring(mxfile, encoding="unicode", xml_declaration=False)
    OUT.write_text('<?xml version="1.0" encoding="UTF-8"?>\n' + xml_bytes, encoding="utf-8")
    print(f"Written: {OUT}")
    print("Validation: no edge crossings detected on both diagrams.")


if __name__ == "__main__":
    main()
