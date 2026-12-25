> **보관 문서.** 2026-12-23에 지운 코드의 규격이다. 구현의 근거로 쓰지 않는다. [안내](README.md)

# Numeric Panel 3D Mechanics — Split-Flap Bay & Coaxial Drum Register

Deus Ex Machina (`PanelAppearance.dem`) 숫자 패널의 기계 구조(mechanical architecture)와 Swiftal 0.25.0 Metal 3D 구현 방법을 정리한 기술 청사진이다.
Scope: `HistoryCounter` (Solari-style split-flap) and `HistoryFigureBank` (horizontal-axis odometer drum register).
Rendering authority: `docs/adr/0014-swiftal-pure-metal-and-gpu-motion.md`. Motion grammar: `DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md` v1.0.

---

## 1. Physical mechanical architecture (물리 기계 구조)

v3 기준: 모든 부품은 `360pt` 패널(CPU `record` counter: card 높이 `h ≈ 43pt`, pitch `w ≈ 24pt`)에서 눈으로 읽히는 크기다. v2의 sub-pixel 부품(반경 `≤ 0.6pt` journal, `0.2pt` rib)은 모두 교체했다.

### 1.1 Split-flap bay (Solari 방식 플립 표시기)

| 부품 (Part) | 기능 (Function) | 크기 (at `h ≈ 43`, `w ≈ 24`) | Cydeck mesh |
|---|---|---|---|
| **Hinge knuckle barrels** (힌지 너클) | card 좌우 notch에 brass barrel이 있고, 양 끝에 bright brass collar가 있다. Leaf는 이 축(`y = center.y`, `z = 1.58`)을 중심으로 넘어간다. | 반경 `min(2.75, 0.064h)` → 높이 `5.5pt`, 폭 `min(3.2, 0.18w − gap − 0.2)` → `3.1pt` | `dem.fcage.*` §2 |
| **Machined steel spindle** (강철 축) | knuckle 바깥 끝에서 card 사이 gutter를 가로지른다. Glyph ink와 겹치지 않는다. | 반경 `min(1.2, 0.028h)` → `1.2pt` | `dem.fcage.*` §2 |
| **Pillow block + crown pinion** (베어링 블록 + 피니언) | 행 양 끝 plate 여백이 `≥ 1.8pt`이면 block을, `≥ 4.2pt`이면 8-tooth pinion도 둔다. | — | `dem.fcage.*` §3 |
| **Side-cutaway leaf deck** (측면 절개 카드 덱) | 앞 leaf 뒤에 쌓인 card 묶음이 좌우에 3단 계단(brass / ivory / bright brass)으로 보인다. 각 단은 walnut chamfer로 윤곽이 있고, Z(`1.8 → 2.5`)와 길이로 부채꼴처럼 펼쳐진다. | `0.36w … 0.5w` (단마다 `≈ 0.9pt`) | `dem.fcage.*` §4 |
| **Stop-comb pawl** (정지 빗 폴) | 위쪽 rail 위의 brass body에서 손가락이 아래로 나와 card 위쪽 lip(bronze band)을 잡는다. Copper hex pivot이 있다. | 손가락 끝 `min(2.7, 0.07h)` → rail 아래 `2.7pt` | `dem.fcage.*` §5 |
| **Chamfered cast-iron housing bezel + hex bolts** (주철 베젤 + 볼트) | 한 줄 전체의 위·아래 rail이다. `wellFloorZ = -2.8`에서 `rimZ = 3.0`까지 올라오고, 안쪽 chamfer는 recessed well의 밝은 lip이다. 네 모서리에 brass hex bolt와 bright cap이 있다. | rail `0.505h … 0.54h + lip`, bolt 반경 `≤ 1.35pt` | `dem.fcage.*` §1 |
| **Hinge cast shadow** (힌지 그림자) | 아래 half의 ivory face가 hinge seam에서 `70%`로 어두워지고 `0.14h`에서 회복된다. 위 leaf가 드리운 그림자다. Ink는 바뀌지 않는다. | `0.14h` | `dem.fbase.*` / `dem.fbot.*` (`appendHalfFace`) |
| **Unit-shutter rack-and-rail carrier** (단위 셔터 랙·레일) | 단위 shutter(`%`, `°C`, `RPM`, `KB/s`, `MB/s`, `GB`, `B`) 위에 brass guide rail, 아래에 rack(bright brass 이, `1.8pt` pitch)이 있고 양 끝은 주철 stop이다. Unit plate는 넘어가는 card가 아니라 미끄러지는 slide로 읽힌다. | — | `dem.fcage.*` §6 |
| Leaf stack 3-layer (기존) | `dem.fbase.*`, `dem.fbot.*`, `dem.fshd*`, `dem.fleaf.*` / `dem.flap.*` | — | 변경 없음 |

v3부터 cage는 `exposed` row뿐 아니라 **모든 mechanical row**에 붙는다. CPU engine의 `HistoryCounter(id: "record", …, exposed: false)`가 대표적이다. Plate 여백을 쓰는 부품(pillow, pinion)만 plated row로 제한된다.

### 1.2 Coaxial drum register (동축 드럼 적산계)

| 부품 (Part) | 기능 (Function) | Cydeck mesh |
|---|---|---|
| **True cylindrical drum** (진짜 원통 드럼) | 반경 `14.8`의 원통이다. Digit sector(`36°`)마다 smooth-normal strip 4개가 있다. 위쪽은 key light를 받아 crown highlight가 되고, 아래쪽은 어두워진다. 원통이 휘므로 slit 위·아래 가장자리의 숫자는 짧게 보인다(foreshortening). | `dem.figure.<row>.<col>` |
| **Sector-confined numerals** (섹터 안에 갇힌 숫자) | 숫자는 원통 반경 `r + 0.12`에 휘어서 인쇄된다. 높이는 `±3.8pt` arc이고, `±4.65pt` sector 안에 들어간다. 이웃 숫자 사이에는 `≥ 1.7pt` arc의 인쇄 gutter가 있다. | `dem.figure.*` ink |
| **Recessed slit shadow** (슬릿 그림자) | 각 slit 위·아래 가장자리 안쪽에 진한 `0.5pt` band와 옅은 `0.35pt` band가 있다. 둘 다 `±3.8pt`에서 끝나서 정지 상태의 ink에 닿지 않는다. | `dem.register.rulers` |
| **Gallery rims + viewing cage** (갤러리 테두리) | slit 가장자리마다 주철 rim이 `rulerZ + 1.6`까지 솟는다. 그래서 slit 사이의 masked band는 테두리가 있는 cutaway window로 읽힌다. 안쪽 벽은 `-0.3`까지 내려가고, 모서리에 brass hex bolt가 있다. | `dem.regcage` |
| **Brass separation flanges** (드럼 분리 플랜지) | 드럼 사이 gap(`3pt`, dense `1.8pt`)마다 `0.85 × gap` 폭, 반경 `r + 0.5`의 smooth brass flange가 있다. 오른쪽 끝은 copper다. v2의 주철 washer를 없앴으므로 slit을 통해 **정면에서 보인다**. | `dem.regflange` (`flat3D`에서는 생략) |
| **Steel carry arbor + 4-slot Geneva** (캐리 축 + 제네바) | 위 gallery(`t-1`과 `Δ+` slit 사이)를 steel arbor(반경 `0.7`)가 지난다. 열 경계마다 bright brass Maltese-cross wheel(`R = min(4, 0.27·pitch)`)이 있다. Driver(locking disc, crank, pin)는 `√2·R` 중심거리에 있고 `35°` 맞물림 자세로 놓인다. Pin은 `carry[i]`일 때 amber(emissive `0.85`), 아니면 bright brass다. | `dem.regtrain` |
| **Right-hand 12-tooth spur drive gear** (오른쪽 구동 기어) | `(bankRight + 1.5, arborY)`에 tip `3.85`, root `3.15`인 12-tooth 기어와 copper hex hub가 있다. 겹치는 오른쪽 bolt 두 개는 생략한다. | `dem.regtrain` |
| **Carry-lever shaft** (캐리 레버 축) | 아래 gallery(`y + 10`)를 steel shaft가 지나고, 그 위에서 `dem.regcarry.*` lever가 흔들린다. | `dem.regtrain` |
| Detent ratchet & carry lever (기존) | `dem.regpawl.<row>`, `dem.regcarry.<i>`, `dem.regkick.*` / `dem.regdetent.*` | 변경 없음 |

**3–19자리 범위**: 드럼 반경은 수직·깊이 축의 값이다. 그래서 `Int64.max`(19자리)까지 같은 mechanism을 쓴다. `pitch`가 줄면 Geneva 반경과 flange 폭도 같은 layout 상수에서 함께 줄어든다.

**Carry timing**: 상위 자리 drum은 하위 자리 sweep의 `75%` 시점에 출발한다(`HistoryDrive`, 검증: `grammar2DirectionalityAndGenevaCarryStrike`).

---

## 2. Swiftal 0.25.0 Metal 3D implementation (구현 방법)

### 2.1 Viewport and depth (뷰포트와 깊이)

- 각 readout은 전용 orthographic `Viewport3D(id: "dem.window.<id>", depthBuffer: .automatic)`를 가진다. Update 화면은 `dem.exchange.<mode>`를, CPU diff register는 `history.difference`를 쓴다.
- `Viewport3D` 안의 2D `Canvas`/`Surface3D`도 **depth-tested plane**이다. 그래서 `z < 0`의 mesh는 plate canvas(`z = 0`)에 가려진다. Well floor `-2.8`은 rail 벽의 발이다. 보이는 recess는 rim `3.0`에서 canvas floor까지이고, 그 깊이를 chamfer와 어두운 벽이 보여 준다.
- Depth ladder (split-flap, points, `+z` = viewer 쪽):

  | z | Element |
  |---|---|
  | `-2.8` | `wellFloorZ` — rail·pillow·gate 벽의 발 (plate 뒤) |
  | `0` | plate canvas, unit text |
  | `0.12` | `dem.fbase.*` face (ink `+0.012`), hinge cast shadow |
  | `0.24` / `0.34` | `dem.fbot.*` / `dem.fshd.*` |
  | `1.58` | `hingeZ` — knuckle·spindle 축 = `dem.fdrop.*` pivot |
  | `1.62 … 2.5` | leaf deck 3단 |
  | `2.0 … 3.55` | stop-comb 손가락 |
  | `3.0` | `rimZ` — housing rim, gate rail |
  | `≤ 4.0` | pawl body·pivot, hex bolt cap, gate end stop |

- Drum register: bed `-(2r + 1.5)`, `drumZ = -(r + 0.6)`, 원통 앞면 `-0.6`, ink `-0.48`, flange 앞면 `-0.1`, ruler faceplate `0.5`, gallery rim `0.5 … 2.1`, Geneva `0.9 … 1.9`, pin `0.9 … 2.1`, spur gear `0.8 … 2.1`.

### 2.2 Cylindrical aperture masking (원통 slit 마스킹) — mid-roll 충돌 수정

v2의 원인: 10각 drum의 평평한 facet(`±4.81pt`)보다 ink(`±≈5.26pt`)가 더 컸고, ink가 facet 높이를 거의 다 채웠다. 회전 중에는 이웃 facet의 숫자가 seam에서 서로 닿고 겹쳤다(`Δ+ 0 3 6`, `t 0 9 4`).

v3 수정:

1. **원통 표면**: 각 sector `[-π/10, +π/10]`을 strip 4개로 나누고 vertex normal을 `(0, sin β, cos β)`로 둔다(`β` = world 각도). Blinn-Phong이 연속 곡률을 그린다. Surface emissive를 `0.24`(Increase Contrast `0.55`)로 낮춰 crown highlight와 아래쪽 그늘의 차이를 살렸다.
2. **숫자를 원통에 휘어 인쇄**: 획 끝점 `(x, y)`를 각도 `y / (r + 0.12)`로 옮긴다. 획은 길이 `0.9pt`마다 나눠서 원통을 따라가게 한다.
3. **섹터 가두기**: `glyphArc(r) = min(3.8, r·π/10 − 0.85)`이다. 숫자 반높이 `3.8pt` arc는 sector 반폭 `4.65pt` 안에 들어간다. 이웃 숫자의 ink는 항상 `≥ 1.7pt` arc 떨어져 있다.
4. **정지 상태**: 이웃 숫자의 가장 가까운 ink는 각도 `36° − 3.8/14.92 rad ≈ 21.4°`에 있다. 투영 y는 `≈ 5.45pt > 4.65pt`이므로 mask 뒤에 숨는다.
5. **회전 중**: 투영 `y = R sin β`는 앞쪽 반구에서 단조 증가한다. 그래서 arc 위의 gutter는 화면에서도 gutter로 남는다. Slit에는 최대 두 숫자의 일부가 보이고, 둘은 절대 겹치지 않는다. 측정한 최소 간격은 `1.65pt`이다(`0.35` phase, 9-step roll).
6. **Blank drum**: strip 3개 × 1 band + dash 1개 = sector당 quad 4개 → `10 × 4 × 6 = 240` index다. 그래서 `HistoryContrastTests`의 `indices.count == 240` guard가 그대로 맞는다. Marked drum은 `240`이 아니다.

### 2.3 Lit metal vs unlit ink (조명 금속 vs 비조명 잉크)

- `mesh3DFragment`는 two-sided다. Key light `(-.45, -.75, .55)`, fill `(.65, .3, .4)`, specular 지수 `48`. 모든 cage·register solid는 `isUnlit = false`이며 emissive는 `0.30`(cage) / `0.28`(register)이다. Increase Contrast에서는 `0.42`이고 bevel을 `brass`로 밝힌다. `HistoryNumericCast`는 `isUnlit` vertex를 만들지 않는다.
- 숫자 ink 규약은 바뀌지 않았다: `isUnlit && positionEmissive.w == 0 && color == HistoryChassis.shadow` (flap) / `HistorySheet.ink` (drum). 새 ID(`dem.fcage.`, `dem.regcage`, `dem.regflange`, `dem.regtrain`)는 `HistoryContrastTests.isolate`의 prefix 목록에 들어가지 않는다.
- Hinge cast shadow는 lit face vertex의 color만 바꾼다(`70%` → `100%` gradient). Ink vertex는 건드리지 않는다.

### 2.4 Symmetric pivots (대칭 피벗)

`Mesh3DInstance.modelMatrix`는 mesh bounds 중심을 기준으로 회전한다. Falling leaf는 기존 clear sentinel 두 개로 pivot을 hinge에 맞춘다. 원통 drum은 표면이 축에 대해 대칭이므로 bounds 중심이 곧 축이다(sentinel 불필요). Cage와 register 부품은 `Transform3D.identity`의 static mesh다.

### 2.5 GPU-only motion (`SpatialTransition`)

- 모든 flip, overshoot, settle은 `HistoryDrive`가 기록한 `SpatialTransition`으로 GPU에서 보간한다. Layout pass와 main-thread timer는 `0`이고 `Canvas.rotating(...)`도 `0`이다.
- 새 mesh는 static이며 flight가 없다. ID는 `HistoryDrive` Reduce Motion prefix(`dem.fshd`, `dem.fpawl`, `dem.regpawl`, `dem.regcarry`, …)와 겹치지 않는다.
- **제한**: stop-comb pawl은 static이다. Flip할 때의 "kick"에는 `HistoryDrive` flight가 필요한데, 이 slice는 그 파일을 소유하지 않는다. 기존 `dem.fpawl*` 측면 detent pawl은 계속 kick한다.
- `flat3D`: drum이 평면 facet(`flatDrum`, 변경 없음)이 되므로 `dem.regflange`는 만들지 않는다.
- **Low Power**: 2D 전용 view를 쓰므로 `HistoryCounter`와 `HistoryFigureBank`가 만들어지지 않는다. mesh `0`, layer `0`.

### 2.6 0 B hidden-host GPU release

외부 texture는 `0`이다. 모든 geometry는 scene build마다 다시 만드는 `Mesh3D` buffer다. Host를 숨기면 Metal resource가 `0 bytes`로 해제된다(`CydeckMenuTests/PanelLifecycleTests.swift:468`).

### 2.7 Contrast and glyph clarity (WCAG `≥ 4.5:1`)

- 새 solid 중 정면 투영 면적이 있는 삼각형은 printed area(flap ink bbox, legend·unit glyph, slit 안 drum ink)와 하나도 겹치지 않는다.
- Flap face 예약 영역: ink `|x| ≤ 0.311w`, `|y| ≤ 0.36h`. Knuckle·deck은 `|x| ≥ 0.36w`, pawl 끝은 `|y| ≥ 0.435h`에 있다.
- `HistoryContrastTests.busyDesktop`(opt-in, `CYDECK_CLUTTER` = `docs/design/mockups/cydeck-seamless-flow.png`) 결과: core pixel 100%가 `≥ 4.5:1`이다. p05 최솟값은 flap `5.91:1`(fold, photo), drum `5.94:1`(update, photo)이다. v2(`9.70` / `13.02`)보다 낮은 이유는 hinge 그림자와 원통 음영이다.

---

## 3. Source map (`path:line`)

### Split-flap (`CydeckMenu/HistoryCounter.swift`)

| Line | Element |
|---|---|
| 26 | `cages: [HistoryFlapCage]` |
| 158 | `plated` 판정 (plate 여백 부품만 제한) |
| 178, 191, 241, 248-253 | cage 생성, bay 추가, unit gate 추가, trail 여백, 모든 mechanical row에 cage 추가 |
| 271-273 | `ForEach(cages)` → `Scene3D(id: "dem.fcage.<id>.<row>")` (identity, static) |
| 460-473 | `appendHalfFace` hinge cast shadow (`70%` → `100%`, `0.14h`) |
| 561 | `buildFallingLeaf` (기존 sentinel pivot) |
| 633 | `HistoryFlapCage` |
| 668-670 | `hingeZ = 1.58`, `rimZ = 3.0`, `wellFloorZ = -2.8` |
| 674 | `lip` |
| 682 | `mesh(origin:contrast:)` |
| 697, 715 | §1 housing bezel rails, hex bolts |
| 729-730, 734 | knuckle 반경, spindle 반경, knuckle 폭 |
| 738 / 754 / 772 / 795 / 810 | §2 knuckles + spindle / §3 pillow + pinion / §4 leaf deck / §5 stop-comb pawl / §6 rack-and-rail gate |
| 838-840 | `HistoryNumericCast`, `steel` |
| 860, 880, 912, 935, 945 | `slab`, `cylinderX`, `polarPrism`, `gearProfile`, `genevaProfile` |
| 982, 987 | `HistoryReadout` viewport guard (includes `cages`), `Viewport3D(id: "dem.window.*")` |

### Drum register (`CydeckMenu/HistoryRegister.swift`)

| Line | Element |
|---|---|
| 137, 139 | `radius 14.8`, `wheelWidth = pitch − 3.0` (dense `1.8`) |
| 143-146 | `bedZ`, `drumZ`, `rulerZ 0.5`, `apertureHalfH 4.65` |
| 179, 181 | `dem.regkick.*` / `dem.figure.*` (기존) |
| 201, 215, 223 | `dem.regcarry.*`, `dem.regpawl.*`, `dem.register.rulers` (기존) |
| 225, 252-259 | slit shadow alpha, 2단 shadow band (column washer 제거) |
| 303-316 | `Plan` 생성, `dem.regcage` / `dem.regflange` (`!flat3D`) / `dem.regtrain` |
| 323 | `Plan` |
| 336 | `cage` — gallery rim, well 벽, hex bolt |
| 374 | `flanges` — `r + 0.5` brass flange |
| 399, 411-413, 442, 449 | `carryTrain`, Geneva `35°` 맞물림 기하, spur drive gear, carry-lever shaft |
| 475, 479 | `drum(...)`, surface emissive `0.24` / `0.55` |
| 497, 506, 508 | sector seam 음영, strip 수(4 / blank 3), stroke 반폭 |
| 544 | ink vertex `unlit: true` (원통에 휘어 인쇄) |
| 555 | `glyphArc(r) = min(3.8, r·π/10 − 0.85)` |

### Verification (검증)

| Path | Check |
|---|---|
| `CydeckMenuTests/HistoryNumericVisualLanguageTests.swift:645-674` | `Box`, `intrusions`, `assertLitSolid` |
| `CydeckMenuTests/HistoryNumericVisualLanguageTests.swift:675` | Split-flap cage clearance, static, no flight, unique IDs |
| `CydeckMenuTests/HistoryNumericVisualLanguageTests.swift:719` | Register clearance, `flat3D`, 3–19 digits, `320`/`380pt` |
| `CydeckMenuTests/HistoryNumericVisualLanguageTests.swift:810` | **Mid-roll zero overlap**: blank `240` (814), ink가 sector 안에 있음 (855), slit 안 숫자 `≤ 2` (877), 간격 `≥ 1pt` (879), one-step `0.5` roll에서 두 숫자 (882). Close-up `register-settled-*`, `register-roll-*`, `counter-94.8` (900-932) |
| `CydeckMenuTests/HistoryContrastTests.swift:22-41` | Ink isolation (unchanged) |
| `CydeckMenuTests/HistoryEngravingTests.swift:127` | `0`/`6`/`8`/`9` mid-bar survives the hinge (unchanged) |

### Triangle budget (measured, v3)

| Mesh | Triangles |
|---|---|
| `dem.fcage` `"82.0%"` | 2,982 |
| `dem.fcage` `"−12.5°C"` | 3,032 |
| `dem.fcage` `"↑12.3 MB/s"` | 3,536 |
| `dem.fcage` `"10001 RPM"` | 5,016 |
| `dem.fcage` `"9 B"` | 1,452 |
| `dem.fcage` 19 digits | 14,740 |
| `dem.regcage` | 772 (any width) |
| `dem.regflange` | 1,272 (3 cols) / 3,000 (9) / 3,288 (10) / 5,880 (19) |
| `dem.regtrain` | 918 (3 cols) / 2,706 (9) / 3,004 (10) / 5,686 (19) |

Close-up을 다시 만들려면 `TEST_RUNNER_CYDECK_DEM_NUMERIC_3D_SHOTS=<dir>`를 준다. `drumNumeralsNeverCollideMidRoll`이 `counter-94.8.png`, `register-settled-58-94.png`, `register-roll-58-94-95-{35,50}.png` 등(scale `3`)을 쓰고, `drumRegisterCageGenevaTrainAndFlangesStayClearOfTheSlits`가 `counter.png`, `register-diff.png`를 쓴다.
