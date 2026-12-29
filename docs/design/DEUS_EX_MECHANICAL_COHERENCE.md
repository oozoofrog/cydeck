# Deus Ex Machina 전체 기계구조 물리 정합성 통합 규격

> 상태: 채택 v1.0 (2026-12-29, 소유자 승인 완료)
> 적용 범위: `Deus Ex Machina`(`PanelAppearance.dem`) 전체 — 상단 무브먼트(`B1`, 뒤쪽 기어열, `B2` 타일), 외곽 짐벌 크래들(`PROC`, `AGENT`, `ALERT` 외장 포드), 하단 전개 베이(`HistoryProcessBay`, `HistoryPlinth`)
> 범위 밖: 설정 창([ADR 0016](../adr/0016-settings-window.md)), `CYDECK` 테마, `HistoryCoreDial` 10:1 캐리 기구, `HistoryRegister` 숫자 바퀴 구조
> 연계 문서: [`DEUS_EX_MACHINA.md`](DEUS_EX_MACHINA.md), [`DEUS_EX_BOARD.md`](DEUS_EX_BOARD.md), [`GRAPHICS_CONTEXT.md`](GRAPHICS_CONTEXT.md), [ADR 0017](../adr/0017-dem-mechanical-coherence.md)

이 문서의 요구 표현(반드시 …해야 한다, …해서는 안 된다, …하기를 권장한다, …하지 않기를 권장한다, …해도 된다)은 RFC 2119와 RFC 8174의 MUST, MUST NOT, SHOULD, SHOULD NOT, MAY를 뜻한다.

## 1. 목표와 핵심 명제

**목표는 DEM 보드의 모든 기어, 축, 브리지, 외장 포드, 하단 베이가 실세계 시계·기계공학 법칙으로 제작 가능한 단일 동력계로 이어지게 만드는 것이다.**

개별 계기(`HistoryCoreDial`, `HistoryFusee`, `HistoryEngine`, `HistoryCalculator`, `HistoryStopBar`)는 이미 기계적 원리를 지킨다(소스 확인). 반면 이 계기들을 잇는 상위 섀시, 뒤쪽 기어열, 코어 스파크, 외장 포드, 하단 베이는 하나의 동력 경로로 연결되지 않았다. 이 규격은 두 단계(Phase 1: 상단 기어열·코어·동력 버스, Phase 2: 짐벌 크래들·6시 통합 PTO 도킹·하단 베이)의 물리적 규칙과 검증 기준을 정한다.

구현은 [ADR 0014](../adr/0014-swiftal-pure-metal-and-gpu-motion.md)와 `AGENTS.md`의 비타협 불변 조건을 반드시 지켜야 한다 (MUST):
- 순수 Swiftal Metal 렌더링, 모션 중 레이아웃 패스 `0`, 메인 스레드 애니메이션 타이머 `0`
- 숨김 시 GPU 리소스 `0 bytes` 해제
- 닫힌 패널 높이 `280 pt` 유지, `320`·`360`·`380 pt` 폭 무클리핑 및 EN/KO 11개 언어 호환
- `PERF-005`(평균 CPU `8 %` 이하)·`PERF-006`(최고 `25 %` 이하) 한도 준수
- Swift Concurrency 전용 (`LockLintTests` 통과)

## 2. 용어 정의

| 용어 | 뜻 |
|---|---|
| 메인플레이트 (`Mainplate`) | `B1`과 `B2`를 한 몸으로 담는 단일 윤곽 기판이다. |
| 동축 복합 축 (`Compound Arbor`) | 서로 다른 Z 평면의 큰 휠과 작은 피니언을 하나의 축과 루비 축받이로 묶어 층간 토크를 전달하는 축이다. |
| 짐벌 크래들 (`Gimbal Cradle`) | 포인터 호버 시에도 평면에 고정되어 외장 포드(`PROC`, `AGENT`, `ALERT`)와 6시 도킹 포트를 지지하는 외곽 프레임이다. |
| 트러니언 핀 (`Trunnion Pin`) | 고정 짐벌 크래들의 3시와 9시 지점에서 현가 무브먼트 본체(`±7°` 틸트)를 지지하는 수평 피벗 핀이다. |
| 6시 PTO 매니폴드 (`6 o'Clock PTO Manifold`) | 보드 하단 중앙(`x = 129`, `y = 239`)에 위치해 B2 타일과 외장 포드의 동력을 하단 `240 pt` 베이 중앙 코어로 전달하는 단일 베벨 도킹 포트다. |

## 3. 현재 구현에서 확인된 물리적 단절 (기준선: `f52f776`)

아래 항목은 커밋 `f52f776`의 소스 정적 분석(`소스 확인`)과 `120 FPS` 실앱 캡처(`실행 관찰`)로 확인했다.

| 영역 | 코드 위치 | 확인된 사실 | 확인 수준 |
|---|---|---|---|
| 뒤쪽 기어열 Z-단차 스파크 | `CydeckMenu/HistoryCaliber.swift:21,150-185`, `HistoryBoard.swift:287-288` | `r > 20` 휠은 `z = -34 pt`, 나머지 휠은 `z = -18 pt`에 놓인다. `meshPoints(in:)`는 `a.isLarge == b.isLarge`를 검사하지 않아 `16 pt` 떨어진 두 평면 사이 허공에서 스파크를 낸다(1팬 `3/4`, 2팬 상위 `4/9`, 3팬 `3/4`). | 소스 확인 |
| 뒤쪽 기어열 림 관통·고립 | `CydeckMenu/HistoryCaliber.swift:49-65,81-125` | 2팬 `uFanL`/`uFanR`(`r = 35.5`, 중심거리 `63.72 pt`)과 3팬 `bank`(`r = 35.46`)의 고체 림이 `3.8–3.9 pt` 서로 파고든다. 하단 `memBig_L(41)`–`midBig(36)`–`memBig_R(41)`은 중심거리 `85.01 pt`로 `+8.01 pt` 떨어져 맞물리지 않는다. 같은 평면 이웃이 `0`개인 기어가 1팬 `18/30`, 2팬 `15/35`, 3팬 `23/34`다. | 소스 확인 |
| 뒤쪽 기어열 회전방향 충돌 | `CydeckMenu/HistoryCaliber.swift:81-109` | 2팬 `z = -18`의 `uInT_L(false)`↔`uCenT(false)`와 `uInB_L(true)`↔`uCenB(true)`(`gap = -0.62 pt`)는 맞물린 이가 같은 방향으로 돈다. | 소스 확인 |
| 지지 없는 부유 축 | `CydeckMenu/HistoryCaliber.swift:41,70-111` | 2팬 `z = -18`의 루비 축받이 `30`개 중 브리지 위(`1.5 pt` 이내)에 놓인 축은 `5`개뿐이다. 나머지 `25`개는 `16 pt` 뒤의 바닥판과 떨어진 채 허공에 뜬다. | 소스 확인 |
| 타일 내부 기어 관통 | `CydeckMenu/HistoryCaliber.swift:200-227`, `HistoryDieTiles.swift:292-313` | `GPU` 내부 기어는 `-7.88 pt`, `MEM`/`SSD`는 `-5.35 pt` 깊이로 서로 관통하며 같은 방향으로 돈다. `CPU`(`4/4`)와 `NET`은 맞물리는 쌍이 `0`개다. | 소스 확인 |
| 코어 `8.3 pt` 단차 스파크·정지 배럴 | `CydeckMenu/HistoryMovement.swift:145-163,197-220` | `drawTrain`(`z = 0`)과 `tens` 기어 링(`z = 8.3`) 사이 `8.3 pt` 공극(중간에 `bridges` `z = 5`, `units` `z = 7.8` 개재)에서 스파크가 난다. `drawBarrel` 외주 26톱니는 `100 %` 미만에서 정지한 채 `tens`와 마찰 스파크를 낸다. `E` 코어는 스파크 접선 부호만 반전되어 회전 역방향으로 불꽃이 튄다. | 소스 확인 |
| 탈진기 포크 기하 불일치 | `CydeckMenu/HistoryMovement.swift:278-287` | 1·2팬 모드에서 `fork`(`z = 3.5`, 길이 `8.0 pt`) 끝이 `balance`(`z = 3`, `r = 12.5`) 중심에서 `11.73 pt` 지점(외곽 림)을 스친다. | 소스 확인 |
| 동력원 고립·혼합 메타포 | `CydeckMenu/HistoryBoard.swift:88-95,558-568`, `HistoryPhysicalLoad.swift:140-177` | `PWR`/`BAT`에서 뒤쪽 기어열로 나가는 출력축이 없다. `B1→CPU` 막대는 CPU 상단 모서리 리벳에서 끊겨 좌측 드럼 구동기어(`x = frame.x + 13`)에 닿지 않는다. 증기·시계 타일 아래에 전기 구리 접점·필라멘트·스파크 갭·IC 핀 8개가 섞여 있다. | 소스 확인 |
| 3중 `Viewport3D` 호버 전단 | `CydeckMenu/SwiftalHistoryScreen.swift:22-39` | 중앙 보드(`history.isometric`)만 호버 시 `±7°` 회전 + 최대 `10 pt` 이동하고, 앞의 외장 포드(`history.rail`)와 뒤의 하단 베이(`history.plinth`)는 평면 고정이다. 커서를 올리면 포드와 요크가 보드에서 뜯겨 어긋난다. | 소스 확인, 실행 관찰 |
| B2 베이 축 관통·단절 | `CydeckMenu/HistoryProcessBayGeometry.swift:161-189`, `HistoryProcessBayMechanisms.swift:112-195` | `z = -2.5` 수직 구동축이 아래쪽 고체 타일(`z = -30...-0.35`)을 관통한다. `sole` 클램프(`z = -2.5`)는 `sole` 브리지(`z = -18`)와 `15.5 pt` 떨어진다. 헤더 플랜지(`x = 129`)와 주 기어(`x = 112`)가 `17 pt` 어긋난다. | 소스 확인 |
| 외장 링키지·하단 3화면 기구학 | `CydeckMenu/HistoryPlinth.swift:488,499-535,687`, `HistoryAgentClutch.swift:483-605`, `HistoryStopBar.swift:517-563`, `HistoryTraceScales.swift:871-962` | `AGENT`/`ALERT` 링키지가 `수납` 버튼 외벽(`x = 238.5`)에, `PROC`가 `CPU·MEM·DISK` 스위치 외벽(`x = 1.5`)에 꽂힌다. `link`(`0.00–0.22 s`)가 날개(`0.24–0.51 s`)보다 먼저 펴져 허공에 도킹한다. `AGENT`는 정지 수직 웜축(Y축) → X축 도그 클러치 → Z축 평기어 허브로 직교 충돌하며 연결 시 리턴 스프링이 사라진다. `ALERT`는 해제(`O`) 클램프가 2번 행 통로 한가운데 뜨고 헤더 종에 해머·트립 링크가 없으며 스트라이커 5행에 `HistoryGlideDrive`가 없다. `PROC`는 대저울 `13.4 %`와 `1.4 %` 분동이 겹치고 틸트 폭이 눈금 호의 `22 %` 미만이며 `HistoryGlideDrive`가 없다. | 소스 확인, 실행 관찰 |

---

## 4. Phase 1 규격 — 상단 기어열, 코어 무브먼트, B2 동력 버스

Phase 1은 상단 무브먼트(`B1` + 뒤쪽 기어열 + `B2` 타일)를 **동평면 피치 접선과 동축 복합 축으로 구성된 실물 가능 기어열**로 정비한다.

### 4.1 동일 평면 맞물림과 동축 단차 전환 (`HistoryCaliber`)

1. **평면 분리 규칙**: 구현은 뒤쪽 기어열의 두 평면(`z = -34 pt` 대차륜 평면, `z = -18 pt` 중간 평면)을 엄격히 구분해야 한다 (MUST).
2. **맞물림 기하 불변 조건**: 같은 Z 평면에서 맞물리는 두 기어 `a`, `b`는 다음 네 조건을 반드시 동시에 만족해야 한다 (MUST).
   - 동일 평면: `a.z == b.z` (`a.isLarge == b.isLarge`)
   - 피치원 접선: `abs(dist(a.center, b.center) - (a.pitchRadius + b.pitchRadius)) <= 0.6 pt`
   - 반대 회전: `a.forward != b.forward`
   - 림 비관통: 같은 평면의 모든 비맞물림 기어 쌍은 `dist(a.center, b.center) >= a.outerRadius + b.outerRadius + 0.8 pt`를 지킨다.
3. **모듈(피치) 통일**: 구현은 기어의 피치 반지름을 `pitchRadius = Float(teeth) * pitch / (2 * .pi)`로 산출하여 정수 반올림에 따른 피치 불일치를 제거해야 한다 (MUST). 예외 없이 `HistoryCaliber`와 `HistoryMovement` 기어열에 적용한다.
4. **동축 복합 축 (`Compound Arbor`)**: `z = -34`와 `z = -18` 사이의 동력 전달은 반드시 같은 중심 좌표 `(x, y)`를 공유하는 동축 휠(`z = -34`)과 소형 피니언(`z = -18`, 같은 `forward` 방향 및 각속도 `ω`)으로만 구성해야 한다 (MUST).
5. **스파크 필터링**: `HistoryCaliber.meshPoints(in:)`는 2번 조건(동일 평면·피치 접선·반대 회전·양쪽 모두 회전 중)을 만족하는 쌍에서만 스파크 접점을 생성해야 한다 (MUST).
6. **모든 축의 브리지 지지**: `z = -18` 평면의 모든 기어 축받이(`hubs`)는 양끝이 나사로 메인플레이트에 고정된 `Bridge` 또는 콕 위에 반드시 놓여야 한다 (MUST).
7. **2·3팬 대형 휠 관통 해소 (소유자 결정: 단차 배치)**: 2팬 `uFanL`/`uFanR`과 3팬 `bank`의 인접 대형 휠은 현재 크기(`r ≈ 35 pt`)를 유지하되 `z = -34 pt`와 `z = -18 pt`에 교차 배치하고 동축 아이들러로 연결해 같은 평면 림 관통을 제거해야 한다 (MUST).
8. **대칭 패리티 보존**: 중앙 수직축(`x = 129`) 위의 단일 기어와 맞물리는 좌·우 대칭 쌍은 반드시 같은 `forward` 방향(중앙 기어의 반대)을 가져야 한다 (MUST).

### 4.2 코어 무브먼트 정속 거버너와 가변 부하열 분리 (`HistoryMovement`)

1. **층간·정지 스파크 금지**: `HistoryMovement.meshPoints`는 `z = 0` 기어열과 `z = 8.3` `tens` 링 사이, 또는 `z = 2` `escape` 휠과 `z = 0` 기어열 사이에 스파크 접점을 생성해서는 안 된다 (MUST NOT).
2. **배럴 외주 톱니 회전**: `drawBarrel`의 외주 26톱니는 `100 %` 미만에서도 `fourth`/`third`와 맞물린 속도로 실제 회전(내부 태엽 감김과 라쳇 분리)해야 한다 (MUST). 정지한 외주 톱니에 스파크를 그려서는 안 된다 (MUST NOT).
3. **E 코어 회전·스파크 접선 일치**: `drawTrain`과 `meshPoints`는 P·E 코어 모두에서 기어 회전 방향(`forward`)과 스파크 분출 접선 방향을 동일 부호 규약으로 일치시켜야 한다 (MUST).
4. **탈진기 포크-밸런스 축 정렬**: `drawFork`의 레버 끝은 밸런스 휠 외곽 림이 아니라 밸런스 축 중심의 임펄스 롤러 반경(`balanceRadius * 0.25` 이내)에 물리적으로 닿아야 하며 (MUST), `z` 순서는 `balance`와 동일하거나 롤러 평면에 맞춰야 한다 (MUST).
5. **역할 명시**: `DEUS_EX_MACHINA.md`와 `DEUS_EX_BOARD.md`는 탈진기(`0.75 s` 정속)를 코어 기어열 구동원이 아닌 **정속 기준 박자 겸 `100 %` 과속 차단 디텐트 게이트**로 명시하기를 권장한다 (SHOULD). (예외: 소유자가 탈진기를 가변 부하 기어열에 직접 직결하기로 변경하면 이 절을 대체한다.)

### 4.3 원동기 동력 버스와 B2 타일 커플링 (`HistoryBoard`, `HistoryDieTiles`, `HistoryPhysicalLoad`)

1. **원동기 입력 축**: `PWR`(플라이휠 후면 피니언) 또는 `BAT`(퓨지 대차륜) 위치 아래 `z = -34`에 주 입력 동축 축(`Main Input Arbor`)을 두고, 뒤쪽 기어열의 첫 대차륜과 접선 맞물림을 구성해야 한다 (MUST).
2. **타일 내부 기어(`HistoryCaliber.inner`) 정합성**: 각 B2 타일 개구부 안의 기어는 정규화 `(0...1)` 비율에 고정 반지름을 얹는 방식을 버리고, 타일 입력 축을 기점으로 실제 피치 접선 좌표(`d = r₁ + r₂`, 반대 회전)로 배치해야 한다 (MUST). 고체 림 관통이나 고립 장식 기어를 남겨서는 안 된다 (MUST NOT).
3. **B1 → CPU 커플링**: `HistoryBoard.traces(_:)`의 `P`/`E` 로드는 CPU 타일 모서리 리벳에서 끝내지 않고, CPU 상단 벨크랭크(피니언 이동 제어) 또는 좌측 드럼 입력 기어(`x = frame.x + 13`)의 베어링 칼라에 물리적으로 결속해야 한다 (MUST).
4. **증기 발전 전기 계통 유지 (소유자 결정)**: `PWR` 하단 필라멘트, `NET` 전신 스파크 갭, 구리 접점, `CPU`–`MEM`/`SSD` 사이 8개 도체 핀의 기존 시각 실루엣을 유지하고, [`DEUS_EX_MACHINA.md`](DEUS_EX_MACHINA.md) §4.4의 "증기 발전 전기 계통"으로 공식 편입한다. `MEM`/`SSD` 경계의 핀 관통부에는 황동 절연 부싱/칼라를 붙여 구조적 마감을 보강해도 된다 (MAY).

---

## 5. Phase 2 규격 — 해상 크로노미터 짐벌 크래들, 6시 통합 PTO 도킹, 하단 베이 기구학

Phase 2는 상단 보드(`B1`+`B2`), 외장 포드(`PROC`/`AGENT`/`ALERT`), B2 프로세스 베이, 하단 3화면의 섀시 계층과 동력 전달을 단일 기계 구조로 통합한다.

### 5.1 해상 크로노미터 짐벌 크래들 (3중 `Viewport3D` 전단 해소)

1. **단일 메인플레이트 칼리버 (`Layer 2`)**: 구현은 `B1`과 `B2`를 하나의 연속된 윤곽 메인플레이트와 황동 베젤로 묶어 단일 강체 칼리버로 표현해야 한다 (MUST).
2. **고정 외곽 짐벌 크래들 (`Layer 1`)**: 외장 포드(`PROC`, `AGENT`, `ALERT`)와 6시 PTO 도킹 매니폴드는 평면에 고정된 **짐벌 크래들 프레임**(`Viewport3D("history.rail")`)에 영구 볼트 체결해야 한다 (MUST).
3. **3시·9시 트러니언 핀 현가**: 고정 짐벌 크래들과 틸트되는 칼리버(`Viewport3D("history.isometric")`, 최대 `±7°`) 사이에는 3시와 9시 지점에 **황동 트러니언 핀과 베어링 소켓**을 명시적으로 그려 호버 틸트가 크래들 내부 현가 운동으로 읽히게 해야 한다 (MUST).
4. **포드-코어 침범 금지**: `ALERT` 포드 브래킷은 2팬 `E` 코어 외곽 휠(`board-local x = 254.9`)과 겹치지 않는 짐벌 크래들 외곽에 체결해야 한다 (MUST).
5. **전폭 동일 배관 토폴로지**: `320`, `360`, `380 pt` 모든 폭에서 `PROC`/`AGENT`/`ALERT`의 도관 경로는 **짐벌 크래들 외곽 통합 채널**을 따라 6시 PTO 매니폴드로 모이는 동일한 위상을 유지해야 한다 (MUST). 폭에 따라 `AGENT` 브래킷을 반으로 쪼개거나(`bridgedForAlert`) 용두 바깥으로 우회시켜서는 안 된다 (MUST NOT).

### 5.2 단일 6시 PTO 도킹 매니폴드 및 전개 순서

1. **단일 중앙 도킹 입력**: B2 프로세스 베이와 `PROC`/`AGENT`/`ALERT` 베이의 모든 동력 링키지는 좌·우 날개(`CPU·MEM·DISK` 스위치 외벽이나 `수납` 버튼 외벽)에 꽂혀서는 안 되며 (MUST NOT), 반드시 **6시 중앙 PTO 매니폴드(`x = 129`, `y = 239`, `bay-local x = 120` 중앙 `100 pt` 코어 상단)** 의 베벨 기어박스로 들어가야 한다 (MUST).
2. **허공 도킹 제거**: 전개 타임라인에서 링키지(`link`)가 도킹하는 대상(6시 매니폴드·중앙 `100 pt` 코어 상단 요크)은 `link` 완료 시점(`0.22 s`) 이전에 이미 제자리에 있거나 동시에 맞물려야 한다 (MUST). 날개(`headLeft`/`headRight`)가 펼쳐지기 전 빈 허공에 플랜지가 떠 있어서는 안 된다 (MUST NOT).
3. **B2 프로세스 베이 후면 PTO 라우팅**:
   - **B2 프로세스 베이 평면 고정 도킹 (소유자 결정)**: `HistoryProcessBayView`는 `history.isometric`의 `±7°` 틸트에서 분리해 `PROC`/`AGENT`/`ALERT` 베이와 동일한 고정 6시 PTO 매니폴드 아래 평면 도킹해야 한다 (MUST).
   - B2 타일에서 6시 매니폴드로 내려가는 수직 PTO 축과 텔레스코핑 레일은 앞면 고체 타일(`z = -30...-0.35`)을 관통해서는 안 된다 (MUST NOT). 타일 사이 틈 또는 후면 평면(`z = -34` / `-18` 전용 채널)을 통해 내려와 `sole` 브리지(`z = -18`)와 동일 Z 평면에서 칼라로 체결해야 한다 (MUST).
   - B2 베이 수납 행(`rowTransform`)은 `z = -18` 뒤쪽 기어열을 관통하지 않는 Z 깊이(예: `z = -26...-31`, 또는 후면 카세트 포켓)에 적재해야 한다 (MUST).
   - B2 베이 헤더의 입력 플랜지(`x = 129`)는 회전 주 기어와 동축이거나 중간 아이들러/샤프트로 직접 맞물려야 한다 (MUST).
   - 무릎 꺾임부(`drawCouplingLink`)는 서로 다른 잇수(`8:9`)의 평기어를 동일 각속도로 돌리지 않고, 실제 90° 베벨 기어 쌍 또는 동일 피치 아이들러로 표현해야 한다 (MUST).
4. **정지 장식 기어 제거**: `PROC`/`AGENT` 외장 포드 및 베이 헤더의 활성 접점에 놓인 정적 `HistoryFoundry.bayMiniGear`는 모두 실제 `GPURotor`(0 레이아웃)로 구동하거나, 정지 시에는 명시적 멈춤쇠(pawl)가 걸린 상태로 표현해야 한다 (MUST).

### 5.3 `AGENT` 클러치 기구학 (`HistoryAgentClutch.swift`)

1. **구동원 연결 및 수직 웜축 회전**: 6시 PTO 매니폴드 → 헤더 크라운 베벨 기어(`GPURotor` 회전) → **수직 웜 샤프트의 나사산 연속 이송(`PrimitiveEmitter.flowPoint` 또는 위상 이동 셰이더, 0 레이아웃)** 순으로 상류 동력이 실제로 움직여야 한다 (MUST).
2. **X축 → Z축 직교 변환**: 수평 스플라인 축(X축 회전)과 우측 종동 평기어(Z축 회전) 사이에는 **수평축 끝 웜 나사가 평기어 외주 상·하단 톱니에 접선 맞물림**하거나 **측면 베벨 피니언으로 직교 전달**하는 기구로 그려야 한다 (MUST). X축 수평축이 Z축 평기어 중심 루비 허브에 옆구리로 직결되어서는 안 된다 (MUST NOT).
3. **리턴 스프링 보존**: 도그 클러치 리턴 스프링은 `.open` 상태에서만 생겼다 `.engaged`에서 사라져서는 안 된다 (MUST NOT). 가동 조(right dog) 뒤쪽 축 위에 상시 배치해 이격 시 늘어나고 체결 시 압축되도록 그려야 한다 (MUST).
4. **에이전트별 부하 속도**: 체결된 각 행의 종동 기어 회전 속도는 시스템 공통 `trains.rotor(.rear)` 고정값이 아니라 해당 에이전트의 활성 세션 수와 CPU 점유율에 비례해야 한다 (MUST). 유휴(`0.0 %`, 세션 `0`) 연결 행은 저속 아이들(예: `0.15 rev/s`)로, 활성 행은 부하에 비례해 가속한다.

### 5.4 `ALERT` 멈춤대·공압 스트라이커·종 연동 (`HistoryStopBar.swift`)

1. **해제(`O`) 안전 클램프 위치 교정**: 해제(`O`) 상태의 안전 잠금 클램프는 2번 행 스트라이커 통로 한가운데(`firstStrikerY + 1.5 * rowPitch`)에 놓여서는 안 된다 (MUST NOT). 헤더 종의 타격 해머 앞(기계적 타격 차단) 또는 Row 1 `O | I` 스위치–리드스크류 연동부에 배치해야 한다 (MUST).
2. **헤더 종 해머와 수직 스톱바 트립 연동**: `drawMiniAlarmBell`에 실제 **타격 해머, 코킹 핀, 해제 잠금바**를 추가해 외장 `ALERT` 포드의 4단계 기계 상태(`.off` / `.armedQuiet` / `.warning` / `.ringing`)와 1:1 일치시키고, 수직 스톱바 상단에서 헤더 종 해머로 이어지는 **트립 레버 링크**를 그려야 한다 (MUST).
3. **기준선 접촉 시 편향/트립 표현**: `isOver == true`인 스트라이커 해머가 수직 기준선을 뚫고 통과하는 대신, 기준선 뒤의 **행별 트립 폴(trip pawl)** 을 밀어 올려 수직 트립 로드에 힘을 전달하는 구조로 표현하기를 권장한다 (SHOULD). (예외: 기존 로그 스케일 상에서 기준선 우측 초과 길이를 직접 읽어야 한다면, 수직선 자리에 가동 래칫 게이트를 두고 해머가 게이트를 밀어 젖히며 통과하는 모습으로 표현한다.)
4. **공압 스트라이커 스프링 보존 및 `HistoryGlideDrive` 적용**: 리턴 스프링은 실린더 글랜드와 해머 칼라 사이를 끊김 없이 완전히 연결(또는 우측 정지벽과 해머 사이 압축)해야 하며 (MUST), 5개 스트라이커 플런저 모두 `history.glide.stopbar.rod.<0..4>`로 GPU 글라이드해야 한다 (MUST).

### 5.5 `PROC` 대저울 역학 및 `HistoryGlideDrive` (`HistoryTraceScales.swift`)

1. **물리적 영점과 가독성 있는 스케일**: 대저울은 좌측 짧은 팔에 프로세스 하중(인장 링크)을, 우측 긴 팔에 평형 분동(poise)을 두거나, 우측 눈금 호에 **명시적 영점 기준선(`0`)** 을 새기고 `tilt` 범위를 눈금 호 전체(최소 `±4.5 pt`, `70 %` 이상)로 넓혀 부하 차이를 즉각 읽을 수 있게 해야 한다 (MUST).
2. **비선형(로그 또는 제곱근) 분동 변위**: `1.4 %`와 `13.4 %`처럼 저·중부하 구간의 분동 위치가 왼쪽 끝에 겹치지 않도록 비선형(예: `sqrt(share)` 또는 로그) 눈금을 적용해 숫자를 가려도 `1 %`·`15 %`·`60 %`·`100 %`가 한눈에 구별되어야 한다 (MUST).
3. **저울 분동 `HistoryGlideDrive` 적용**: 5개 행의 저울 분동(및 빔 각도)은 `history.glide.scale.<0..4>`로 GPU 글라이드해 값 갱신 시 점프하지 않아야 한다 (MUST).
4. **인라인 트레이스 계기 보강**: 선택된 행의 인라인 유리관(`drawInlineTraceStrip`)은 좌측 압력 매니폴드 입구와 눈금 틱을 갖춰 단순 막대가 아닌 압력 피스톤 게이지로 읽히게 하기를 권장한다 (SHOULD). (예외: `27 pt` 높이 제약으로 틱이 `4.5:1` 대비나 가독성을 해치면 틱을 생략한다.)

---

## 6. 검증 계획 (요구별 확인 방법)

| 요구 묶음 | 검증 방법 | 합격 기준 |
|---|---|---|
| Phase 1: `HistoryCaliber` 동평면·접선·반대회전·브리지 지지 | `HistoryMovementTests` + 신규 `HistoryCaliberKinematicsTests` | ① 모든 `meshPoints` 쌍이 `a.z == b.z`, `a.forward != b.forward`, `abs(gap) <= 0.6 pt` ② 같은 평면 비맞물림 쌍 림 간격 `>= 0.8 pt` ③ `z = -18` 모든 `hub`가 `Bridge` `1.5 pt` 이내 ④ `inner` 타일 기어 관통 `0`건 |
| Phase 1: `HistoryMovement` 스파크·배럴·포크 | `HistoryMovementTests` + `HistoryCoreDialTests` | ① `z = 0 ↔ z = 8.3` 및 `z = 0 ↔ z = 2` 스파크 `0`건 ② `E` 코어 스파크 접선 부호 일치 ③ 배럴 외주 톱니 `< 100 %`에서 `rotor.rate != 0` ④ 포크 끝이 밸런스 임펄스 롤러 반경 이내 |
| Phase 2: 짐벌 크래들·6시 PTO·전폭 토폴로지 | `HistoryPlinthTests` + `HistoryProcessBayTests` | ① `320`/`360`/`380 pt` 전폭에서 `ALERT` 포드·배관 침범 `0`건 및 단일 위상 ② 모든 링키지 종점이 6시 중앙 도킹 영역(`bay-local x ∈ [88, 188]`) 내부 ③ B2 베이 수직축 Z 깊이가 고체 타일(`-30...-0.35`)과 비충돌 ④ 120 FPS 라이브 캡처에서 호버 틸트 시 트러니언 핀 정합 |
| Phase 2: `AGENT`·`ALERT`·`PROC` 기구학·글라이드 | `HistoryPlinthTests` + 120 FPS 라이브 캡처 | ① `AGENT` 상단 베벨·수직 웜·개별 에이전트 휠 속도 차등 ② `ALERT` 해제 클램프가 스트라이커 행(`y >= firstStrikerY`) 비침범, 스트라이커 5행 `history.glide.` 존재 ③ `PROC` `1.4 %` vs `13.4 %` 분동 X 간격 `>= 6 pt`, `history.glide.` 존재 ④ 0-레이아웃 패스(`ThemeShiftTests`) 및 `LockLintTests` 통과 |
| 성능 예산 (`PERF-005`, `PERF-006`) | `scripts/measure-cpu.swift` 동시 60초 × 3회 측정 | 평균 CPU `<= 8 %`, 최고 `<= 25 %`, GPU-only 프레임 `>= 98 %`, 숨김 시 `0 bytes` |

---

## 7. 확정된 소유자 결정 (2026-12-29)

1. **전기 메타포 (`PWR` 필라멘트·`NET` 스파크 갭·8핀)**: 기존 전기 실루엣을 유지하고 [`DEUS_EX_MACHINA.md`](DEUS_EX_MACHINA.md) §4.4에 "증기 발전 전기 계통"으로 공식 등재한다.
2. **B2 프로세스 베이(`HistoryProcessBayView`) 틸트 소속**: 고정 6시 PTO 매니폴드 아래 평면 고정으로 배치해 `PROC`/`AGENT`/`ALERT` 베이와 조작감·도킹 물리를 통일한다.
3. **2·3팬 `B1` 대형 휠 림 관통 해소**: `z = -34 pt` / `z = -18 pt` 단차 교차 배치 + 동축 아이들러로 현재 크기(`r ≈ 35 pt`)를 유지한다.
4. **구현 순서**: 규격·ADR 커밋 후 **Phase 1(상단 기어열·코어 무브먼트·동력 버스) → Phase 2(짐벌 크래들·6시 PTO·하단 베이)** 순으로 순차 구현·검증한다.
5. **선택 패널 자체 변신 (2026-12-29 소유자 결정)**: B2 6개 타일(`CPU`/`MEM`/`GPU`/`SSD`/`NET`/`BAT`)과 외장 3개 포드(`PROC`/`AGENT`/`ALERT`) 선택 시 6시 하단에 별도 베이를 늘리지 않고, **비선택 보드 부품이 `-Z`·외곽 레일로 분리·수납(`HistoryCaliberParting`/`HistoryPartingDrive`, GPU 전용 `scale == .one`, `opacity == 1`)되고 선택한 패널 자체가 본체 중앙 작업대(`280 pt` 창 내부)로 이동·전개**한다. 변신된 헤더 코어는 선택한 타일·포드의 실제 기구(라이프니츠 드럼·캠 더미·7날 조리개·크로스바·공압관·퓨지/증기 조속기·저울·클러치·종)와 실측 수치·부하색을 연속 승계한다. 6시 PTO 하단 도킹(`y = 263 pt`)은 업데이트 서비스 베이(`HistoryUpdateBay`) 전용으로 유지한다.
