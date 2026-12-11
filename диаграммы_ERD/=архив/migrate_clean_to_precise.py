# -*- coding: utf-8 -*-
"""Convert CLEAN monolithic entity boxes to swimlane rows; keep tuned edge routes."""
from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from pathlib import Path

SRC = Path(__file__).with_name("ER_onlain_shkola_CLEAN.drawio")
OUT = Path(__file__).with_name("ER_onlain_shkola_PRECISE.drawio")

HEADER_H = 32
ROW_H = 22
PAD_TOP = 8
PAD_BOTTOM = 8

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


def parse_rows(value: str) -> tuple[str, list[str]]:
    title_m = re.search(r"<b>.*?>(.*?)<", value, re.I | re.S)
    title = title_m.group(1).strip() if title_m else "ENTITY"
    title = re.sub(r"<[^>]+>", "", title)
    parts = re.split(r"<br\s*/?>", value, flags=re.I)
    rows: list[str] = []
    for p in parts[2:]:
        t = re.sub(r"<[^>]+>", "", p).strip()
        if t:
            rows.append(t)
    return title, rows


def style_attr(style: str, key: str) -> float | None:
    m = re.search(rf"{key}=([0-9.]+)", style)
    return float(m.group(1)) if m else None


def y_to_row(exit_y: float, box_h: float, n_rows: int) -> int:
    y = exit_y * box_h
    inner = y - PAD_TOP - HEADER_H
    if inner <= 0:
        return 0
    idx = int(round((inner - ROW_H / 2) / ROW_H))
    return max(0, min(n_rows - 1, idx))


def row_id(entity_id: str, idx: int) -> str:
    return f"{entity_id}__r{idx}"


def row_by_substring(rows: list[str], needle: str, default: int = 0) -> int:
    n = needle.lower()
    for i, r in enumerate(rows):
        if n in r.lower():
            return i
    return default


# (source_row, target_row) — точная привязка к строке атрибута
EDGE_ROWS: dict[str, tuple[int, int]] = {
    # Инфологическая
    "e_rol": (0, 0),
    "e_ps": (0, 3),  # ID родителя → ФИО ученика (роли в связи)
    "e_meth": (0, 0),
    "e_incl": (0, 0),
    "e_cons": (0, 0),
    "e_enr": (0, 0),
    "e_gen": (0, 0),
    "e_cert": (0, 0),
    "e_pay": (0, 0),
    "e_teach": (3, 1),
    "e_dz": (3, 1),
    "e_aud": (0, 0),
    "e_senr": (3, 0),
    "e_icert": (3, 0),
    "e_pays": (3, 0),
    # Даталогическая — FK к конкретным столбцам
    "d_rr": (0, 2),
    "d_ur": (0, 1),
    "d_uab": (0, 3),
    "d_pp": (0, 1),
    "d_pstu": (0, 2),
    "d_meth": (0, 3),
    "d_spc": (0, 1),
    "d_col": (1, 1),
    "d_cen": (0, 2),
    "d_lh": (0, 1),
    "d_ec": (0, 1),
    "d_ep": (0, 1),
    "d_teach": (0, 2),
    "d_hstu": (0, 2),
    "d_aud": (0, 1),
    "d_senr": (0, 1),
    "d_icert": (0, 3),
    "d_pays": (0, 2),
}


def is_entity_cell(cell: ET.Element) -> bool:
    if cell.get("vertex") != "1" or cell.get("edge") == "1":
        return False
    st = cell.get("style", "")
    if "fillColor=" not in st or "strokeColor=" not in st:
        return False
    if "swimlane" in st:
        return False
    cid = cell.get("id", "")
    if cid.startswith(("title", "note", "legend")):
        return False
    return cell.find("mxGeometry") is not None


def convert_diagram(root: ET.Element) -> None:
    layer = root.find("./mxGraphModel/root")
    if layer is None:
        return

    entities: dict[str, ET.Element] = {}
    meta: dict[str, dict] = {}

    for cell in layer.findall("mxCell"):
        if not is_entity_cell(cell):
            continue
        eid = cell.get("id")
        value = cell.get("value", "")
        title, rows = parse_rows(value)
        if not rows:
            continue
        geo = cell.find("mxGeometry")
        meta[eid] = {
            "title": title,
            "rows": rows,
            "orig_h": float(geo.get("height", "150")),
            "width": float(geo.get("width", "280")),
        }
        entities[eid] = cell

    for eid, cell in entities.items():
        m = meta[eid]
        geo = cell.find("mxGeometry")
        h = PAD_TOP + HEADER_H + len(m["rows"]) * ROW_H + PAD_BOTTOM
        geo.set("height", str(int(h)))

        fill_m = re.search(r"fillColor=([^;]+)", cell.get("style", ""))
        stroke_m = re.search(r"strokeColor=([^;]+)", cell.get("style", ""))
        fill = fill_m.group(1) if fill_m else "#dae8fc"
        stroke = stroke_m.group(1) if stroke_m else "#6c8ebf"

        cell.set("value", m["title"])
        cell.set("style", ENTITY_STYLE.format(header=HEADER_H, fill=fill, stroke=stroke))
        for i, text in enumerate(m["rows"]):
            row = ET.SubElement(
                layer,
                "mxCell",
                {
                    "id": row_id(eid, i),
                    "value": text,
                    "style": ROW_STYLE,
                    "vertex": "1",
                    "parent": eid,
                },
            )
            ET.SubElement(
                row,
                "mxGeometry",
                {
                    "y": str(HEADER_H + i * ROW_H),
                    "width": str(int(m["width"])),
                    "height": str(ROW_H),
                    "as": "geometry",
                },
            )

    for cell in layer.findall("mxCell"):
        if cell.get("edge") != "1":
            continue
        src = cell.get("source")
        tgt = cell.get("target")
        if not src or not tgt or src not in meta or tgt not in meta:
            continue
        eid = cell.get("id", "")
        st = cell.get("style", "")
        label = cell.get("value", "") or ""
        if eid in EDGE_ROWS:
            sr, tr = EDGE_ROWS[eid]
        elif label:
            sr = row_by_substring(meta[src]["rows"], label, 0)
            tr = row_by_substring(meta[tgt]["rows"], label, 0)
        else:
            exit_y = style_attr(st, "exitY")
            entry_y = style_attr(st, "entryY")
            sr = y_to_row(exit_y if exit_y is not None else 0.35, meta[src]["orig_h"], len(meta[src]["rows"]))
            tr = y_to_row(entry_y if entry_y is not None else 0.35, meta[tgt]["orig_h"], len(meta[tgt]["rows"]))
        sr = max(0, min(len(meta[src]["rows"]) - 1, sr))
        tr = max(0, min(len(meta[tgt]["rows"]) - 1, tr))
        cell.set("source", row_id(src, sr))
        cell.set("target", row_id(tgt, tr))
        st = re.sub(r"exitY=[0-9.]+;?", "exitY=0.5;", st)
        st = re.sub(r"entryY=[0-9.]+;?", "entryY=0.5;", st)
        cell.set("style", st)


def verify(path: Path) -> None:
    tree = ET.parse(path)
    ids = {c.get("id") for c in tree.findall(".//mxCell") if c.get("id")}
    bad = []
    for cell in tree.findall(".//mxCell[@edge='1']"):
        for end in ("source", "target"):
            ref = cell.get(end)
            if not ref or "__r" not in ref:
                bad.append(f"{cell.get('id')}: missing row port on {end}={ref}")
            elif ref not in ids:
                bad.append(f"{cell.get('id')}: unknown {end}={ref}")
    if bad:
        raise RuntimeError("Verification failed:\n" + "\n".join(bad))
    n = len([c for c in tree.findall(".//mxCell") if c.get("edge") == "1"])
    print(f"Verified {n} edges — all row-level ports OK")


def main() -> None:
    tree = ET.parse(SRC)
    mxfile = tree.getroot()
    mxfile.set("agent", "migrate_clean_to_precise")
    for diagram in mxfile.findall("diagram"):
        convert_diagram(diagram)
        layer = diagram.find("./mxGraphModel/root")
        if layer is None:
            continue
        for cell in layer.findall("mxCell"):
            if cell.get("id") in ("note1", "note2"):
                cell.set(
                    "value",
                    "Каждый атрибут — отдельная строка (точка подключения). Маршруты без пересечений (каналы).",
                )

    ET.indent(mxfile, space="  ")
    OUT.write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(mxfile, encoding="unicode"),
        encoding="utf-8",
    )
    verify(OUT)
    print(f"OK: {OUT}")


if __name__ == "__main__":
    main()
