# Cydeck 저부하 시각언어 (Low-Load Visual Language v1.1)

> **상태**: v1.1 구현, 2026-12-19 사용자 검토 승인. v1.0(정지 후 1초마다 한 톱니씩 움직이는 Quiet 단계)은 2026-12-19 검토에서 반려됐다. 검토 메모: "부하가 줄어들면 팬과 기어가 그냥 느려지게 해주세요 주사율을 줄이지 말고."  
> **적용 범위**: 두 테마(`CYDECK`, Deus Ex `dem`)의 컴팩트 HUD([OverlayHost.swift](../../Sources/CydeckMenu/OverlayHost.swift))와 메인 패널([PanelHost.swift](../../Sources/CydeckMenu/PanelHost.swift)). 단계와 구동 페이스 모델은 [LoadTier.swift](../../Sources/CydeckMenu/LoadTier.swift), Deus Ex 구동은 [HistoryDrive.swift](../../Sources/CydeckMenu/HistoryDrive.swift), 휴지 폴은 [HistoryRest.swift](../../Sources/CydeckMenu/HistoryRest.swift)에 있다.  
> **목적**: 부하가 낮은 화면이 "프레임이 떨어진 애니메이션"으로 보이지 않게 한다. 낮은 부하는 낮은 프레임 수가 아니라 낮은 속도로 보인다.

이 문서의 요구 표현(반드시 …해야 한다, …해서는 안 된다, …하기를 권장한다, …하지 않기를 권장한다, …해도 된다)은 RFC 2119와 RFC 8174의 MUST, MUST NOT, SHOULD, SHOULD NOT, MAY를 뜻한다.

---

## 1. 움직임은 60 fps로 돌거나 잠긴다. 그 사이는 없다

| 금지 항목 | 이전 동작 | 확정 원칙 |
|---|---|---|
| **저FPS 연속 재생** | v1.16.0까지 HUD는 `.adaptive(maximum: 30, lowPower: 0)`, 메인 패널은 저전력에서 1 fps로 같은 루프를 재생했다. | 호스트는 연속 루프를 `Motion.loopFPS`(60 fps)로 재생하거나 아예 재생하지 않아야 한다 (MUST). |
| **스텝 재생** | v1.0의 Quiet 단계는 기어열을 세우고 1초마다 1톱니씩 움직였다. 검토에서 주사율을 낮춘 것처럼 보인다는 이유로 반려됐다. | 구현은 낮은 부하를 표현하려고 연속 기구를 세우거나 끊어 움직여서는 안 된다 (MUST NOT). |
| **CPU 부하에 따른 감속** | 해당 없음(기존에도 금지). | 구현은 높은 부하에서 기구의 속도나 프레임 수를 낮춰서는 안 된다 (MUST NOT). 스트레인 점수가 `60` 이상이면 기구는 기준 속도로 돈다. |

## 2. 표면은 Active 또는 Stasis에 있다

| 단계 | 들어가는 조건 | 그리는 방식 |
|---|---|---|
| **Active** | Stasis가 아닌 모든 경우 | 연속 루프를 60 fps로 재생한다. 속도는 3절의 구동 페이스와 측정 RPM을 따른다. |
| **Stasis** | 저전력 모드 또는 Reduce Motion. HUD는 창이 가려졌거나 잠자기 중일 때도 해당한다. | 움직임이 없다. 잠금 자세로 그린다(5절). |

- 프레임 정책은 두 가지뿐이다. 움직임을 허용하면 `.capped(60)`, 허용하지 않으면 `.onDemand`다. 메인 패널의 Transformer 비행 중에는 기존대로 `.capped(120)`을 쓴다.
- Stasis 씬은 무한 애니메이션(회전 중인 로터, `duration <= 0`인 진행형 효과, 반복 `SpatialTransition`)을 담아서는 안 된다 (MUST NOT).
- 씬은 `DisplayOptions.load`와 `DisplayOptions.pace`만 읽는다. 연속 루프는 `options.loops`(Active이고 Reduce Motion이 아님)로, 잠금 자세는 `options.still`(Stasis 또는 Reduce Motion)로 가른다.

## 3. 부하가 줄면 속도가 줄어든다

### 3.1 구동 페이스 (`LoadPace`)

Deus Ex의 연속 기구는 시스템 스트레인 점수(CPU·GPU·메모리 사용률의 평균)에 맞춰 속도를 바꾼다.

| 항목 | 값 |
|---|---|
| 페이스 레벨 | `0`(공회전) … `8`(기준 속도) |
| 공회전 속도 | 기준 속도의 `0.3`배(`idleRate`) |
| 레벨별 속도 | `0.3^(1 − 레벨/8)`. 한 레벨은 약 `1.16`배다. |
| 점수 → 목표 레벨 | 점수 `25` 이하는 `0`, `60` 이상은 `8`, 그 사이는 선형 |
| 감속 | 한 번에 1레벨 |
| 가속 | 한 번에 최대 3레벨 |
| 변경 간격 | 최소 `0.4초`. 호스트는 씬을 다시 만들 때마다 평가한다. |

- 기준 속도는 v1.16.0의 속도(구동 휠 `0.34초/톱니`)와 같다. 공회전에서는 `1.13초/톱니`다.
- 부하가 기준에서 공회전으로 떨어지면 기구는 평가 8번에 걸쳐 느려진다. 부하가 다시 오르면 평가 3번 안에 기준 속도로 돌아온다.
- 텔레메트리 샘플 주기는 `2초`(`AppModel.refreshInterval`)다. 샘플만 들어오는 화면에서 감속은 약 `16초`, 가속은 약 `6초` 걸린다. 포인터 조작처럼 씬을 더 자주 다시 만드는 동안에는 `0.4초` 간격까지 빨라진다.
- 구현은 페이스가 바뀔 때 기구를 그 순간 보이는 각도에서 이어서 돌려야 한다 (MUST). `HistoryDrive`는 각 반복 비행의 주기만 `1/속도`배로 다시 잡는다.
- 페이스는 레이어 id 접미사로 전달된다. `dem.train.shafts` / `dem.case.live`는 기준 속도, `….pace.<n>`은 레벨 `n`, `….still`은 잠금이다. 레벨이 바뀌어도 `HistoryDrive`는 씬이 바뀌었다고 판정하지 않는다.
- 구동 페이스는 보드 기어열(`dem.train.*`)과 케이스 구동부(`dem.case.*`, 랙, 스핀들, 커플러, 보조 기구)에 적용된다. 업데이트 교환 화면(`dem.exchange.*`)과 Transformer 비행은 기준 속도를 유지한다.
- 호스트는 표면마다 `LoadPace`를 따로 가진다. 구현은 페이스를 계산하려고 타이머를 추가해서는 안 된다 (MUST NOT).

### 3.2 팬

- 두 테마의 팬 로터는 측정 RPM을 따른다. 회전 속도는 `0.12 + (RPM 비율) × 0.56`회전/초다(v1.16.0과 같다).
- `0 RPM`인 팬은 돌지 않는다. 멈추는 로터는 가장 가까운 블레이드 피치에 정박한다.
- `CYDECK` 테마에는 기어열이 없다. 이 테마에서 부하의 감소는 팬 속도와 수치로만 보인다.

## 4. 금지 패턴 요약

- 호스트는 포인터 유무, 휴지 시간, 팬 정지를 이유로 프레임 정책을 바꿔서는 안 된다 (MUST NOT).
- 구현은 Active에서 연속 기구에 유한 비행(틱, 비트)을 써서는 안 된다 (MUST NOT). Active의 연속 기구는 선형 반복 비행만 쓴다.

## 5. Stasis는 잠긴 이유를 보여 준다

| 요소 | CYDECK | Deus Ex |
|---|---|---|
| **테두리** | 모서리 L자 브래킷 대신 `2.5pt` 간격의 평행선 두 줄(`=`). 브래킷이 있는 표면(HUD, 독립 창 패널)에만 해당한다. | 해당 없음 |
| **팬** | 로터 정박. `rpm > 0`이면 12시에서 시작해 RPM 비율만큼 그린 호와 12시 눈금, `0 RPM`이면 12점 점선 링 | 로터 정박. 허브 숫자가 측정 RPM을 보인다 |
| **기어열** | 해당 없음 | 현재 각도에서 잠금(`duration 0`) |
| **휴지 폴** (`dem.rest.*`) | 해당 없음 | 톱니를 물고 팔이 붉은색으로 바뀐다(업데이트 교환의 `offline` 브레이크와 같은 색 언어) |

- Active에서 휴지 폴은 톱니에서 `14°` 들린 채 대기한다. 페이스가 가장 낮을 때도 내려오지 않는다.
- Stasis에서 Active로 돌아올 때 폴이 `0.10초`에 먼저 들리고, 기어열은 잠겼던 각도에서 이어서 돈다.
- 기어열은 실행마다 배치가 달라진다. 폴은 부품 풋프린트 사이로 림이 가장 많이 드러난 휠의 오른쪽 위에 자동으로 달린다. HUD 배율에서 약 `16 × 5pt`다.

## 6. v1.0에서 철회한 것

Quiet 단계, 3초 진입 유예, 샘플당 비트, `CYDECK` 브래킷 수축과 RX 래치 핑, Quiet의 팬 점선 링, Deus Ex 앵커 폴의 틱은 모두 제거했다. "팬이 도는 Mac은 60 fps를 유지한다(안 B)"는 결정은 v1.1에서 모든 Mac에 적용된다.

## 7. 불변 조건과 검증 기준

1. **Pure Swiftal Metal, 레이아웃 0, 메인 스레드 애니메이션 타이머 0** (MUST): 속도 변화는 GPU 반복 비행의 주기 변경으로만 실행한다.
2. **100% CPU에서 무저하** (MUST): 점수 `60` 이상은 항상 레벨 `8`이다.
3. **숨김 시 GPU 잔류 `0 B`** (MUST): 숨긴 호스트의 동작은 이 규격으로 바뀌지 않는다.
4. **접근성** (MUST): Reduce Motion은 항상 Stasis다. Increase Contrast에서 Stasis의 팬 표시는 `Ink.text` 색을 쓰고, 휴지 폴은 업데이트 브레이크 폴과 같은 고대비 메시(`HistoryMechanism.brakePawl(contrast:)`)를 쓴다.
5. **검증**: `LowLoadVisualLanguageTests`가 아래를 확인한다.
   - 점수와 레벨, 레벨과 속도의 대응. 감속 1레벨, 가속 3레벨, `0.4초` 간격.
   - 두 테마 × HUD 두 스타일에서 팬이 도는 Active 씬은 모든 페이스에서 무한 루프를 유지하고, Stasis 씬에는 무한 애니메이션이 없다.
   - Deus Ex 구동 휠이 페이스가 바뀔 때마다 그 순간의 각도에서 이어지고, 주기가 `기준 주기 / 속도`가 되고, 항상 선형 반복 비행이다. 같은 페이스의 재렌더는 비행을 다시 시작하지 않는다.
   - 메인 패널에서 케이스와 보드의 모든 반복 비행이 같은 배율로 느려진다.
   - HUD 호스트와 메인 패널 호스트에서 부하가 떨어지면 레벨이 `8`에서 `0`까지 한 단계씩 내려가고, 그동안 단계는 Active, 프레임 정책은 `.capped(60)`이다. Deus Ex HUD는 팬이 `0 RPM`이고 레벨이 `0`일 때도 렌더러가 `isAnimating == true`다.
   - Reduce Motion인 HUD는 Stasis와 `.onDemand`다. 메인 패널은 저전력 모드에서 바로 Stasis에 들어갔다가 Active로 돌아온다.
   - Stasis에서 기어열이 잠기고 폴이 물리며, 깨어날 때 잠겼던 각도에서 이어진다.
6. **육안 확인**: 아래 명령은 테마별 HUD의 18초 영상 프레임(60 fps PNG 1080장)을 내보낸다. 바쁜 상태에서 부하가 떨어져 팬과 기어가 느려지고, 부하가 다시 오르고, 마지막 2초는 Stasis다. `CYDECK_DEM_SEED=<정수>`는 Deus Ex 기어 배치를 고정한다.

   ```bash
   CYDECK_LOW_LOAD_FILM=<출력 디렉터리> swift test --filter LowLoadVisualLanguageTests
   ```

## 연계 규격

- 숫자 플랩·드럼: [DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md](DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md)
- 업데이트 교환과 `dem.brake.*`: [DEUS_EX_UPDATE_VISUAL_LANGUAGE.md](DEUS_EX_UPDATE_VISUAL_LANGUAGE.md)
- 그래픽 불변 조건: [GRAPHICS_CONTEXT.md](GRAPHICS_CONTEXT.md)
