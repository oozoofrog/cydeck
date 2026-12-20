#!/usr/bin/env python3
"""Generate a self-contained Korean viewer for HistoryContrastTests' CSV and local PNGs."""

import argparse
import csv
import json
import math
from pathlib import Path
from urllib.parse import quote


SCENES = {
    "digits": "숫자·단위 비교", "system": "시스템", "processes": "프로세스", "agents": "에이전트",
    "memory": "메모리", "settings": "설정", "update": "업데이트", "update-wide": "업데이트 19자리",
    "hud": "HUD", "hud-update": "HUD 업데이트", "fold": "패널 → HUD", "unfold": "HUD → 패널",
}
LAYERS = {
    "text": "문자·단위", "flap": "플랩 숫자", "drum": "회전통 숫자",
    "plot": "그래프 주요 선", "events": "이벤트 표시",
}
BACKGROUNDS = {
    "photo": "사진 중앙", "left": "사진 왼쪽", "right": "사진 오른쪽",
    "fine": "작은 격자", "fine-inverse": "작은 격자 반전",
    "coarse": "큰 격자", "coarse-inverse": "큰 격자 반전",
    "noise": "색 잡음", "noise-inverse": "색 잡음 반전",
    "0": "검정 0", "255": "흰색 255",
}
NUMBERS = "core_pixels p05 median threshold pct_at_threshold cells equal_cell_pct worst_cell_pct x_pt y_pt".split()


def read_measurements(path):
    scenes = {}
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        missing = set(["surface", "layer", "background"] + NUMBERS) - set(reader.fieldnames or [])
        if missing:
            raise ValueError("누락된 CSV 열: " + ", ".join(sorted(missing)))
        for row in reader:
            scene, layer, bg = (row[k] for k in ("surface", "layer", "background"))
            if not all((scene, layer, bg)):
                raise ValueError(f"{reader.line_num}행의 화면, 레이어 또는 배경 이름이 비었습니다.")
            values = {k: float(row[k]) for k in NUMBERS}
            if not all(math.isfinite(v) and v >= 0 for v in values.values()):
                raise ValueError(f"{reader.line_num}행의 측정값을 확인하세요.")
            layers = scenes.setdefault(scene, {}).setdefault(layer, {})
            if bg in layers:
                raise ValueError(f"{reader.line_num}행 중복: {scene} / {layer} / {bg}")
            layers[bg] = values
    if not scenes:
        raise ValueError("대비 측정 결과가 없습니다.")
    return scenes


def report(csv_path):
    scenes = read_measurements(csv_path)
    directory = csv_path.parent
    captures = {p.name for p in directory.glob("*.png") if p.is_file()}
    data = []
    # Preserve the capture order, including the seven numerically named gray backgrounds.
    for key in sorted(scenes, key=lambda name: name != "system"):
        layers = scenes[key]
        names = dict.fromkeys(bg for rows in layers.values() for bg in rows)
        backgrounds = []
        for bg in names:
            filename = key + ("" if bg == "photo" else "-" + bg) + ".png"
            label = BACKGROUNDS.get(bg, "회색 " + bg if bg.isdecimal() else bg)
            backgrounds.append(dict(key=bg, title=label,
                                    url=quote(filename) if filename in captures else None))
        data.append(dict(key=key, title=SCENES.get(key, key), backgrounds=backgrounds,
                         layers=[dict(title=LAYERS.get(k, k), rows=rows) for k, rows in layers.items()]))
    # Embedding avoids file:// fetch restrictions. Escape markup even inside script data.
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
    return HTML.replace("@CSV@", quote(csv_path.name)).replace("@DATA@", payload)


HTML = r"""<!doctype html>
<html lang="ko"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>화면 대비 검토 · Cydeck</title>
<style>
:root{--paper:#f4f4ef;--ink:#173332;--dim:#506660;--rule:#d9dfd9;--mint:#d6f3e7;--sea:#00604e;--rust:#a6381b}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font:15px/1.56 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo","Malgun Gothic",sans-serif;word-break:keep-all;font-variant-numeric:tabular-nums}
main,header>div{width:min(1180px,93%);margin:auto}
header{background:#102f30;color:white;padding:25px 0}
header>div,.row,.links{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:10px}
header a{color:#d8eee8}
.brand{font:bold 12px ui-monospace,monospace;letter-spacing:.16em;color:#ebc386}
h1,h2,h3,p,figure{margin:0}
h1{font-size:clamp(25px,3vw,33px);letter-spacing:-.04em}
h2{font-size:21px;letter-spacing:-.03em}
h3{font-size:17px}
p,small,figcaption{color:var(--dim)}
small,figcaption{font-size:13px}
a{color:var(--sea);text-underline-offset:4px}
.links{justify-content:start;gap:16px;font-size:14px}
select,button{border:1px solid #bbc9c2;color:inherit;background:#fff;font:inherit;border-radius:8px;padding:8px 13px;cursor:pointer}
select{max-width:100%}
button:hover{border-color:var(--sea);background:var(--mint)}
button[aria-pressed=true]{background:var(--ink);color:white;border-color:var(--ink)}
:focus-visible{outline:3px solid #d07500;outline-offset:2px}
nav{display:flex;gap:6px;flex-wrap:wrap;margin:17px 0}
nav button{font-size:14px;font-weight:600}
.grid{display:grid;grid-template-columns:minmax(300px,400px) minmax(0,1fr);align-items:start;gap:18px}
article,figure,footer{border:1px solid var(--rule);border-radius:14px;background:white;padding:20px;min-width:0}
figure{position:sticky;top:12px;padding:15px}
article+article{margin-top:16px}
.stage{min-height:205px;display:grid;place-items:center;margin:12px 0;background:#ebefec;border-radius:7px;overflow:hidden}
#photo{position:relative;max-width:100%;overflow:hidden}
img{display:block;width:100%;height:auto}
#focus{position:absolute;outline:2px solid #fff75f;box-shadow:0 0 0 4px #291215,inset 0 0 0 1px #291215;pointer-events:none}
#absent{padding:24px;text-align:center}
#files{display:flex;flex-wrap:wrap;gap:5px 14px;font-size:13px;margin:7px 0 0}
label{font-weight:600}
input{accent-color:var(--sea)}
.controls{display:flex;align-items:center;gap:6px;flex-wrap:wrap;margin:14px 0 9px}
.controls button{font-size:14px}
.scroller{overflow-x:auto}
table{width:100%;border-collapse:collapse;text-align:right;font-size:14px;white-space:nowrap}
th,td{padding:9px 7px;border-bottom:1px solid var(--rule)}
th:first-child,td:first-child{text-align:left}
thead th{color:var(--dim);font-size:13px;font-weight:600}
tbody tr:last-child>*{border-bottom:0}
tr.current{background:#eef8f3}
td button,th button{padding:2px 4px;border:0;background:transparent;text-align:inherit;font-weight:600;line-height:1.55}
td strong{font-size:19px;display:block;letter-spacing:-.03em}
td small{display:block;font-weight:400;font-size:12px}
.warn{color:var(--rust)}
#reading{border-left:3px solid var(--sea);background:#f0f8f5;padding:12px 14px;margin:10px 0 14px;border-radius:0 6px 6px 0}
#reading b{font-size:18px}
#reading p{font-size:14px;margin-top:3px}
details{margin-top:12px}
summary{cursor:pointer;font-weight:600;color:var(--sea)}
footer{margin:18px 0 32px}
footer p{margin:.6em 0;font-size:14px}
footer b{color:var(--ink)}
code{font-size:.92em}
[hidden]{display:none!important}
@media(max-width:930px){.grid{grid-template-columns:minmax(250px,34%) minmax(0,1fr);gap:10px}article,figure{padding:12px}}
@media(max-width:780px){.grid{display:flex;flex-direction:column;align-items:stretch}figure{position:static}.stage{max-height:none}nav{gap:5px}nav button{font-size:13px;padding:7px 10px}article{padding:14px 12px}td,th{padding:7px 4px}td strong{font-size:17px}#photo{max-width:min(100%,315px)}}
</style>
</head><body>
<header><div><div><div class="brand">CYDECK &nbsp; / &nbsp; DEUS EX</div><h1>화면 대비 검토</h1></div>
<div><div id="counts"></div><div class="links"><a href="@CSV@">측정 CSV</a><a href="#method">측정 방법과 한계</a></div></div></div></header>
<main>
<noscript>이 보고서의 화면과 배경을 선택하려면 자바스크립트를 켜세요. 측정값은 상단 CSV에서도 확인할 수 있습니다.</noscript>
<nav id="scenes" aria-label="화면 선택"></nav>
<div class="grid">
<figure>
<div class="row"><label for="background">배경 선택</label><select id="background"></select></div>
<div class="stage"><div id="photo"><img id="image" alt=""><div id="focus" hidden></div></div>
<p id="absent" hidden>이 배경에는 측정값만 있습니다. 아래에서 저장된 캡처를 선택하세요.</p></div>
<figcaption>
<div class="row"><a id="original" target="_blank" rel="noopener"></a><label><input type="checkbox" id="mark" checked> 최저 칸 표시</label></div>
<p id="location"></p>
<details><summary>저장된 PNG 파일</summary><div id="files"></div></details>
</figcaption>
</figure>
<section>
<article>
<div class="row"><h2 id="title"></h2><small id="conditions"></small></div>
<p>각 열에서 가장 낮은 수치를 고르면 해당 배경과 위치로 이동합니다.</p>
<div class="scroller"><table aria-label="레이어별 최저 기준 충족률">
<thead><tr><th scope="col">레이어</th><th scope="col">대비 기준</th><th scope="col">칸 평균 최저</th><th scope="col">한 칸 최저</th><th scope="col">한 칸 위치<br>표시 단위 pt</th></tr></thead>
<tbody id="summary"></tbody></table></div>
<small>두 최저치는 따로 계산합니다. 같은 최저치가 여럿이면 현재 배경을 우선하고, 하나를 대표로 표시합니다.</small>
</article>
<article>
<div class="row"><h2>배경별 측정값</h2><b id="selected"></b></div>
<div class="controls" role="group" aria-label="레이어 선택" id="layers"></div>
<div id="reading" aria-live="polite"></div>
<div class="scroller"><table aria-label="선택한 레이어의 배경별 대비">
<thead><tr><th scope="col">배경 선택</th><th scope="col">칸 평균</th><th scope="col">한 칸 최저</th><th scope="col">위치 (pt)</th><th scope="col">픽셀 충족률</th><th scope="col">대비 하위 5%</th><th scope="col">중앙값</th></tr></thead>
<tbody id="values"></tbody></table></div>
</article>
</section>
</div>
<footer id="method">
<h2>측정 방법과 한계</h2>
<p><b>픽셀 충족률</b>은 각 레이어의 핵심 픽셀 중 표에 적힌 대비 기준 이상인 비율입니다. 같은 장면에서 해당 표시를 지우기 전후의 합성 색상을 비교합니다. 검정과 흰색으로 다시 그렸을 때 녹색 채널 차이가 230 이상인 픽셀만 측정합니다.</p>
<p><b>칸 평균</b>은 화면을 20 × 20pt로 나누고 핵심 픽셀이 8개 이상인 칸마다 충족률을 구해 같은 비중으로 평균한 값입니다. 작은 단위 기호도 큰 숫자와 비슷한 비중으로 살펴볼 수 있습니다. <b>한 칸 최저</b>는 그중 가장 낮은 충족률입니다. 좌표는 화면 왼쪽 위를 기준으로 한 칸의 시작점입니다. 2배율 원본에서 한 칸은 40 × 40픽셀입니다.</p>
<p><b>배경과 파일</b>은 사진을 세 위치에 맞춘 조건, 작은 격자와 큰 격자, 색 잡음과 각 반전 무늬, 무채색 일곱 단계로 구성합니다. 기본 캡처에서 사진 중앙은 <code>화면명.png</code>, 나머지 저장본은 <code>화면명-배경명.png</code>입니다. 사진 파일 <code>tokyo.jpg</code>의 원본은 Bryan MacKinnon의 <a href="https://commons.wikimedia.org/wiki/File:Kabukicho-at-night.jpg">Kabukicho-at-night.jpg (Wikimedia Commons)</a>입니다.</p>
<p><b>해석 범위</b>는 한국어 예시 데이터와 고정된 시점의 캡처에 한정됩니다. 표는 CSV에 기록된 반올림 수치를 사용합니다. 완전히 가려진 획, 획 가장자리, 전체 전환 구간, 모든 배경이나 사용자의 실제 판독 능력은 평가하지 않습니다. 숫자·단위 비교 화면은 표시부 검사용 예시입니다. 문자와 숫자 4.5 대 1, 그래프와 이벤트 3 대 1은 검토용 기준입니다. WCAG 적합성 인증에 사용할 수 없습니다.</p>
<div class="links"><a href="https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html">WCAG 2.2 문자 대비</a><a href="https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html">WCAG 2.2 비문자 대비</a></div>
</footer>
</main>
<script id="data" type="application/json">@DATA@</script>
<script>
"use strict";
const el = id => document.getElementById(id);
const data = JSON.parse(el("data").textContent);
const pc = v => v.toFixed(2) + "%";
const pos = r => "(" + r.x_pt + ", " + r.y_pt + ")";
const amount = n => n.toLocaleString("ko-KR");
const conditionCount = new Set(data.flatMap(s => s.backgrounds.map(b => b.key))).size;
const measurements = data.flatMap(s => s.layers).reduce((n,l) => n + Object.keys(l.rows).length, 0);
el("counts").textContent = "화면 " + data.length + "개 · 배경 " + conditionCount + "개 · 측정 " + amount(measurements) + "건";

let scene, layer, bg;
function node(tag, text, parent) {
    const n = document.createElement(tag);
    n.textContent = text;
    parent.appendChild(n);
    return n;
}
function control(parent, text, action, active) {
    const b = node("button", text, parent);
    b.type = "button";
    b.onclick = action;
    if (active !== undefined) b.setAttribute("aria-pressed", String(active));
    return b;
}
function markCell() {
    const image = el("image"), focus = el("focus"), r = layer.rows[bg.key];
    focus.hidden = !r || !bg.url || !el("mark").checked || !image.naturalWidth;
    if (focus.hidden) return;
    el("photo").style.width = image.naturalWidth / 2 + "px";
    focus.style.left = 200 * r.x_pt / image.naturalWidth + "%";
    focus.style.top = 200 * r.y_pt / image.naturalHeight + "%";
    focus.style.width = 4000 / image.naturalWidth + "%";
    focus.style.height = 4000 / image.naturalHeight + "%";
}
el("image").onload = markCell;
el("mark").onchange = markCell;
el("background").onchange = e => choose(layer, scene.backgrounds[e.target.selectedIndex]);

function minimum(l, key) {
    const available = scene.backgrounds.filter(b => Object.hasOwn(l.rows, b.key));
    const value = Math.min(...available.map(b => l.rows[b.key][key]));
    const ties = available.filter(b => l.rows[b.key][key] === value);
    const pick = ties.includes(bg) ? bg : ties.find(b => b.url) || ties[0];
    const trailing = ties.length === 1 ? "" : " 외 " + (ties.length - 1) + "개";
    return {value, pick, name:pick.title + trailing, detail:ties.map(b => b.title).join(", ")};
}
function summaryRow(l) {
    const tr = node("tr", "", el("summary"));
    if (l === layer) tr.className = "current";
    const count = Object.keys(l.rows).length;
    const name = node("th", l.title, tr);
    name.scope = "row";
    if (count < conditionCount) node("small", count + "개 측정", name);
    const limits = new Set(Object.values(l.rows).map(r => r.threshold));
    node("td", [...limits].map(t => t + ":1").join(" / "), tr);
    for (const key of ["equal_cell_pct","worst_cell_pct"]) {
        const m = minimum(l, key);
        const b = control(node("td", "", tr), "", () => choose(l, m.pick));
        b.title = m.detail;
        b.setAttribute("aria-label", l.title + (key === "equal_cell_pct" ? " 칸 평균 " : " 한 칸 ") + pc(m.value) + " " + m.name);
        node("strong", pc(m.value), b).className = m.value < 100 ? "warn" : "";
        node("small", m.name, b);
        if (key === "worst_cell_pct") node("td", pos(l.rows[m.pick.key]), tr);
    }
}
function choose(l, b) {
    const focused = document.activeElement;
    const group = ["summary","layers","values"].map(el).find(n => n.contains(focused));
    const idx = group ? [...group.querySelectorAll("button")].indexOf(focused) : -1;
    layer = l;
    bg = b;
    el("background").value = bg.key;
    el("selected").textContent = bg.title;
    el("summary").replaceChildren();
    scene.layers.forEach(summaryRow);
    el("layers").replaceChildren();
    for (const item of scene.layers) control(el("layers"), item.title, () => choose(item,bg), item === layer);
    el("values").replaceChildren();
    for (const item of scene.backgrounds) {
        const r = layer.rows[item.key];
        const tr = node("tr", "", el("values"));
        if (item === bg) tr.className = "current";
        const head = node("th", "", tr);
        head.scope = "row";
        control(head, item.title, () => choose(layer,item), item === bg);
        if (r) {
            for (const value of [pc(r.equal_cell_pct), pc(r.worst_cell_pct), pos(r), pc(r.pct_at_threshold),
                                 r.p05.toFixed(2), r.median.toFixed(2)]) node("td", value, tr);
        } else node("td", "측정 없음", tr).colSpan = 6;
    }
    const r = layer.rows[bg.key], read = el("reading");
    read.replaceChildren();
    if (r) {
        node("b", "칸 평균 " + pc(r.equal_cell_pct) + "  ·  한 칸 최저 " + pc(r.worst_cell_pct), read);
        node("p", layer.title + " · " + amount(r.cells) + "칸 · 핵심 픽셀 " + amount(r.core_pixels) + "개 · 기준 " + r.threshold + ":1", read);
    } else node("p", "이 배경에서 선택한 레이어의 측정값이 없습니다.", read);
    el("location").textContent = r ? layer.title + " · 최저 칸 " + pos(r) + " pt" : "";
    el("photo").hidden = !bg.url;
    el("absent").hidden = !!bg.url;
    el("original").hidden = !bg.url;
    el("mark").disabled = !bg.url || !r;
    el("focus").hidden = true;
    if (bg.url) {
        const img = el("image");
        img.alt = scene.title + " · " + bg.title + " 캡처";
        el("original").href = bg.url;
        el("original").textContent = decodeURIComponent(bg.url) + " ↗";
        if (img.getAttribute("src") !== bg.url) img.src = bg.url;
        else markCell();
    }
    if (idx >= 0) group.querySelectorAll("button")[idx].focus({preventScroll:true});
}
function openScene(s) {
    scene = s;
    el("title").textContent = s.title;
    el("conditions").textContent = "배경 " + s.backgrounds.length + "개 · 캡처 " + s.backgrounds.filter(b => b.url).length + "개";
    [...el("scenes").children].forEach((b,i) => b.setAttribute("aria-pressed", String(data[i] === s)));
    el("background").replaceChildren();
    el("files").replaceChildren();
    for (const b of s.backgrounds) {
        const label = b.title + (b.url ? "" : " · 수치만");
        el("background").add(new Option(label,b.key));
        if (b.url) {
            const link = node("a", decodeURIComponent(b.url), el("files"));
            link.href = b.url;
            link.target = "_blank";
            link.rel = "noopener";
        }
    }
    choose(s.layers.find(l => l.title === layer?.title) || s.layers[0],
           s.backgrounds.find(b => b.key === bg?.key) || s.backgrounds.find(b => b.url) || s.backgrounds[0]);
}
for (const s of data) control(el("scenes"), s.title, () => openScene(s));
openScene(data[0]);
</script>
</body></html>"""


def main():
    parser = argparse.ArgumentParser(description="Cydeck 대비 측정 CSV로 오프라인 HTML 보고서를 만듭니다.")
    parser.add_argument("source", type=Path, help="contrast.csv 또는 파일이 들어 있는 폴더")
    source = parser.parse_args().source.expanduser()
    source = source / "contrast.csv" if source.is_dir() else source
    try:
        output = source.with_name("report.html")
        if source.resolve() == output.resolve():
            parser.error("입력 파일과 출력 경로가 같습니다.")
        output.write_text(report(source), encoding="utf-8")
    except (OSError, ValueError, TypeError, csv.Error) as exc:
        parser.error(str(exc))
    print(output)


if __name__ == "__main__":
    main()
