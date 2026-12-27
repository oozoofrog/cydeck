# Cydeck 저부하 시각언어 (Low-Load Visual Language v1.1)

> **상태**: v1.1 구현, 2026-12-19 사용자 검토 승인. v1.0(정지 후 1초마다 한 톱니씩 움직이는 Quiet 단계)은 2026-12-19 검토에서 반려됐다. 검토 메모: "부하가 줄어들면 팬과 기어가 그냥 느려지게 해주세요 주사율을 줄이지 말고."  
> **적용 범위**: `CYDECK` 테마의 컴팩트 HUD([OverlayHost.swift](../../CydeckMenu/OverlayHost.swift))와 두 테마(`CYDECK`, Deus Ex `dem`)의 메인 패널([PanelHost.swift](../../CydeckMenu/PanelHost.swift)). Deus Ex에는 HUD가 없다. 단계와 구동 페이스 모델은 [LoadTier.swift](../../CydeckMenu/LoadTier.swift), Deus Ex의 바퀴는 [HistoryTrains.swift](../../CydeckMenu/HistoryTrains.swift), 탈진기와 숫자 링은 [HistoryMovementDrive.swift](../../CydeckMenu/HistoryMovementDrive.swift)에 있다.  
> **목적**: 부하가 낮은 화면이 "프레임이 떨어진 애니메이션"으로 보이지 않게 한다. 낮은 부하는 낮은 프레임 수가 아니라 낮은 속도로 보인다.

이 문서의 요구 표현(반드시 …해야 한다, …해서는 안 된다, …하기를 권장한다, …하지 않기를 권장한다, …해도 된다)은 RFC 2119와 RFC 8174의 MUST, MUST NOT, SHOULD, SHOULD NOT, MAY를 뜻한다.

---

## 1. 각 화면의 프레임 상한과 기구의 속도를 구분한다

| 금지 항목 | 이전 동작 | 확정 원칙 |
|---|---|---|
| **저FPS 연속 재생** | v1.16.0까지 HUD는 `.adaptive(maximum: 30, lowPower: 0)`, 메인 패널은 저전력에서 1 fps로 같은 루프를 재생했다. | 호스트는 2절의 화면별 프레임 상한을 지켜야 한다 (MUST). 움직임을 멈출 때는 `.onDemand`를 쓴다. |
| **스텝 재생** | v1.0의 Quiet 단계는 기어열을 세우고 1초마다 1톱니씩 움직였다. 검토에서 주사율을 낮춘 것처럼 보인다는 이유로 반려됐다. | 구현은 낮은 부하를 표현하려고 연속 기구를 세우거나 끊어 움직여서는 안 된다 (MUST NOT). |
| **CPU 부하에 따른 감속** | 해당 없음(기존에도 금지). | 구현은 높은 부하에서 기구의 속도나 프레임 수를 낮춰서는 안 된다 (MUST NOT). 스트레인 점수가 `60` 이상이면 기구는 기준 속도로 돈다. |

## 2. 표면은 Active 또는 Stasis에 있다

| 단계 | 들어가는 조건 | 그리는 방식 |
|---|---|---|
| **Active** | Stasis가 아닌 모든 경우 | 아래 표에 따라 연속 루프를 재생한다. 속도는 3절의 구동 페이스와 측정 RPM을 따른다. |
| **Stasis** | 저전력 모드 또는 Reduce Motion. HUD는 창이 가려졌거나 잠자기 중일 때도 해당한다. | 움직임이 없다. 잠금 자세로 그린다(5절). |

| 화면 | 기본 프레임 정책 |
|---|---|
| 열린 `CYDECK` 패널 | 기본값은 `.capped(30)` (`Motion.openPanelFPS`). CRT 효과 전환(`CRTTransition`)이나 테마 전환(`ThemeShift`) 중에만 `.capped(60)` (`Motion.loopFPS`)을 쓴다. |
| Deus Ex 보드 | 한가하면 `.capped(30)` (`HistoryCadence.calmFPS`). 부하가 높거나 코어가 폭주할 때, 부품·숫자·카메라가 움직이거나 화면이 전환될 때는 `.capped(60)` (`Motion.loopFPS`). [보드 규격 3.5절](DEUS_EX_BOARD.md#35-한가한-보드는-30-fps로-그린다)을 따른다. |
| `CYDECK` 컴팩트 HUD | `.capped(60)` (`Motion.loopFPS`) |
| 패널과 HUD 사이의 비행 | `.capped(120)` (`Motion.oneShotFPS`) |

- 테마 전환 중에는 Core Animation이 화면을 이동시키고 Metal이 CRT 영상을 그린다. `ThemeShift.Tube`는 Metal 표시 지연을 최대 `0.05초`(60 fps에서 3프레임)까지 고려한다.
- 텔레메트리와 탭 등의 전환을 보간하는 작업은 약 `33 ms`마다 실행된다(`Motion.transitionFPS` = `30 Hz`). CRT와 테마 전환 중에도 이 주기는 유지된다. HUD와 패널 사이의 비행은 별도로 처리한다.
- 측정할 때는 실행 환경 변수 `CYDECK_PANEL_FPS`에 `1`부터 `120` 사이의 정수를 지정해 두 테마의 열린 패널 상한을 바꿀 수 있다. 값이 없거나 유효하지 않으면 기본 정책을 따른다. 비행, `.onDemand`, 전환 작업의 주기, 컴팩트 HUD의 `CYDECK_OVERLAY_FPS` 설정은 그대로 유지한다. Deus Ex에서 상한을 낮추면 빠른 톱니가 거꾸로 도는 것처럼 보일 수 있다.
- Stasis 씬은 무한 애니메이션(회전 중인 로터, `duration <= 0`인 진행형 효과, 반복 `SpatialTransition`)을 담아서는 안 된다 (MUST NOT).
- 예외가 하나 있다. Deus Ex 보드에서 코어가 `100 %`이면 저전력 모드에서도 그 코어의 무브먼트와 뒤쪽 기어열이 돈다. 멈춘 링에는 `100 %`를 나타낼 숫자가 없기 때문이다. 호스트는 그동안 기본값으로 `.capped(60)`을 쓴다. Reduce Motion에서는 이 예외가 없다.
- 씬은 단계와 페이스를 `DisplayOptions`에서 읽는다. 연속 루프는 `options.loops`(Active이고 저전력 모드와 Reduce Motion이 아님)로, 잠금 자세는 `options.still`(Stasis, 저전력 모드 또는 Reduce Motion)로 가른다.

## 3. 부하가 줄면 속도가 줄어든다

### 3.1 구동 페이스 (`LoadPace`)

Deus Ex의 연속 기구는 시스템 스트레인 점수(CPU·GPU·메모리 사용률의 평균. 결함이나 경고가 있으면 최소 `60`)에 맞춰 속도를 바꾼다.

| 항목 | 값 |
|---|---|
| 페이스 레벨 | `0`(공회전) … `8`(기준 속도) |
| 공회전 속도 | 기준 속도의 `0.3`배(`idleRate`) |
| 레벨별 속도 | `0.3^(1 − 레벨/8)`. 한 레벨은 약 `1.16`배다. |
| 점수 → 목표 레벨 | 점수 `25` 이하는 `0`, `60` 이상은 `8`, 그 사이는 선형 |
| 감속 | 한 번에 1레벨 |
| 가속 | 한 번에 최대 3레벨 |
| 변경 간격 | 최소 `0.4초`. 호스트는 씬을 다시 만들 때마다 평가한다. |

- 기준 속도는 Deus Ex 보드의 바퀴가 `1.2`톱니/초로 도는 속도(`HistoryTrains.calm`)다. 공회전에서는 `0.36`톱니/초다. Swiftal은 회전 속도를 `1/256`회전/초 단위로 반올림한다. 그래서 바퀴마다 실제 속도가 조금 다르다.
- 부하가 기준에서 공회전으로 떨어지면 기구는 평가 8번에 걸쳐 느려진다. 부하가 다시 오르면 평가 3번 안에 기준 속도로 돌아온다.
- 텔레메트리 샘플 주기는 `2초`(`AppModel.refreshInterval`)다. 샘플만 들어오는 화면에서 감속은 약 `16초`, 가속은 약 `6초` 걸린다. 포인터 조작처럼 씬을 더 자주 다시 만드는 동안에는 `0.4초` 간격까지 빨라진다.
- 구현은 페이스가 바뀔 때 기구를 그 순간 보이는 각도에서 이어서 돌려야 한다 (MUST). `HistoryTrains`가 톱니 수마다 위상을 보관한다. 패널이 가려지면 그 각도에서 멈추고, 다시 보이면 이어서 돈다(`ANI-008`).
- 페이스는 `DisplayOptions.pace`로 전달된다. 코어의 층 id는 `100 %`에서만 접미사 `.run`을 갖는다. 페이스 레벨이 바뀌어도 `HistoryMovementDrive`는 비행을 다시 선언하지 않는다.
- 구동 페이스는 보드의 뒤쪽 기어열, 타일 내부 기어열과 증기, 핀, 접점의 흐름에 적용된다. 두 코어의 기어열은 각 코어의 사용률을, CPU 타일의 계단 드럼과 구동 바퀴는 CPU 사용률을 따르며, 탈진기와 숫자 링에는 적용되지 않는다.
- 호스트는 표면마다 `LoadPace`를 따로 가진다. 구현은 페이스를 계산하려고 타이머를 추가해서는 안 된다 (MUST NOT).

### 3.2 팬

- 두 테마의 팬 로터는 측정 RPM을 따른다. 회전 속도는 `0.12 + (RPM 비율) × 0.56`회전/초다(v1.16.0과 같다).
- `0 RPM`인 팬은 돌지 않는다. 멈추는 로터는 가장 가까운 블레이드 피치에 정박한다.
- `CYDECK` 테마에는 기어열이 없다. 이 테마에서 부하의 감소는 팬 속도와 수치로만 보인다.

## 4. 금지 패턴 요약

- 호스트는 포인터 유무, 휴지 시간, 팬 정지를 이유로 프레임 정책을 바꿔서는 안 된다 (MUST NOT). Deus Ex 보드의 예외는 2절에 있다.
- 구현은 Active에서 연속 기구에 유한 비행(틱, 비트)을 써서는 안 된다 (MUST NOT). Active의 연속 기구는 일정한 속도로 돈다. 탈진기는 예외다.
- Deus Ex 코어의 탈진기(밸런스 휠, 앵커, 이스케이프 휠)는 가감속하는 반복 비행을 쓴다. 이 비행은 층이 보이는 동안 끝나지 않는다. 밸런스 휠과 이스케이프 휠에는 이음매가 없고, 앵커는 박자마다 한 번 반대쪽 멈춤핀으로 튕긴다. 박자는 `100 %` 미만에서 부하와 상관없이 `0.75초`다. `100 %`에서는 앵커가 떨어져 박자가 없다.

## 5. Stasis는 잠긴 이유를 보여 준다

| 요소 | CYDECK | Deus Ex |
|---|---|---|
| **테두리** | 모서리 L자 브래킷 대신 `2.5pt` 간격의 평행선 두 줄(`=`). 브래킷이 있는 표면(HUD, 독립 창 패널)에만 해당한다. | 해당 없음 |
| **팬** | 로터 정박. `rpm > 0`이면 12시에서 시작해 RPM 비율만큼 그린 호와 12시 눈금, `0 RPM`이면 12점 점선 링 | 로터 정박. 허브 숫자가 측정 RPM을 보인다 |
| **기어열** | 해당 없음 | 현재 각도에서 회전 속도 `0`. 2절의 `100 %` 예외가 여기에도 적용된다 |

- Stasis에서 Active로 돌아오면 기어열은 잠겼던 각도에서 이어서 돈다.

## 6. v1.0에서 철회한 것

Quiet 단계, 3초 진입 유예, 샘플당 비트, `CYDECK` 브래킷 수축과 RX 래치 핑, Quiet의 팬 점선 링, Deus Ex 앵커 폴의 틱은 모두 제거했다. 팬이 도는지와 관계없이 2절의 화면별 정책을 따른다.

## 7. 불변 조건과 검증 기준

1. **Pure Swiftal Metal, 레이아웃 0, 메인 스레드 애니메이션 타이머 0** (MUST): 속도 변화는 GPU 회전 속도의 변경으로만 실행한다.
2. **100% CPU에서 무저하** (MUST): 점수 `60` 이상의 목표는 항상 레벨 `8`이다.
3. **숨김 시 GPU 잔류 `0 B`** (MUST): 숨긴 호스트의 동작은 이 규격으로 바뀌지 않는다.
4. **접근성** (MUST): Reduce Motion은 항상 Stasis다. Increase Contrast에서 Stasis의 팬 표시는 `Ink.text` 색을 쓴다.
5. **검증**: `LowLoadVisualLanguageTests`가 아래를 확인한다.
   - 점수와 레벨, 레벨과 속도의 대응. 감속 1레벨, 가속 3레벨, `0.4초` 간격.
   - CYDECK의 X-Ray HUD에서 Active 씬은 페이스 `0`, `4`, `8`에서 무한 루프를 유지한다. 두 HUD 스타일의 Stasis 씬에는 무한 애니메이션이 없다.
   - HUD에서 부하가 떨어지면 레벨이 한 단계씩 내려가고, 그동안 단계는 Active로 유지된다. Reduce Motion에서는 Stasis와 `.onDemand`다.
   - 열린 `CYDECK` 패널은 CRT와 테마 전환 중 60 fps로 동작하고 전환이 끝나면 부하와 관계없이 30 fps로 돌아온다. 두 테마의 상한 설정 범위와 저전력 모드, Reduce Motion, 비행의 우선순위를 확인한다. `LowPowerViewTests`는 저전력 모드를 해제하면 열린 `CYDECK` 패널과 한가한 Deus Ex 보드가 30 fps로 복귀하는지 확인한다.
   - Deus Ex에는 HUD가 없다. `DeusExBoardTests`는 저전력 모드에서도 B1과 B2의 수치가 갱신되고 기구는 정지해 있는지, 그리고 `100 %` 예외를 확인한다. 메인 패널의 페이스와 잠금은 두 테마에서 확인한다.
6. **육안 확인**에 쓰는 `LowLoadVisualLanguageTests.filmLoadFallingAndRising`은 `CYDECK_LOW_LOAD_FILM`이 가리키는 디렉터리에 CYDECK HUD의 18초 영상 프레임을 내보낸다. 마지막 2초는 Stasis다.

## 연계 규격

- Deus Ex 보드: [DEUS_EX_BOARD.md](DEUS_EX_BOARD.md)
- Deus Ex 테마의 기준: [DEUS_EX_MACHINA.md](DEUS_EX_MACHINA.md)
- 그래픽 불변 조건: [GRAPHICS_CONTEXT.md](GRAPHICS_CONTEXT.md)
