# CYDECK 부하 특수 효과 설계 명세

이 문서의 요구 표현(반드시 …해야 한다, …해서는 안 된다, …하기를 권장한다, …하지 않기를 권장한다, …해도 된다)은 RFC 2119와 RFC 8174의 MUST, MUST NOT, SHOULD, SHOULD NOT, MAY를 뜻한다.

- **문서 상태**: 설계 제안 (초안)
- **대상 버전 기준선**: Cydeck `v1.23.0` (`693c5cd`), Swiftal `0.26.1`
- **적용 대상**: CYDECK(Cyberpunk) 테마의 Main Panel, X-Ray HUD, Minimal HUD, `CyberSound`
- **관련 문서**: [GRAPHICS_CONTEXT.md](GRAPHICS_CONTEXT.md), [ADR 0014](../adr/0014-swiftal-pure-metal-and-gpu-motion.md), [LOW_LOAD_VISUAL_LANGUAGE.md](LOW_LOAD_VISUAL_LANGUAGE.md), [PARTICLE_DIRECTION.md](alt/PARTICLE_DIRECTION.md)

---

## 1. 목표와 범위 밖을 먼저 고정한다

이 명세는 CYDECK 테마가 Mac 하드웨어 부하를 시각·청각적으로 표현하는 규칙을 정의한다. 단일 장치 폭주, 다중 장치 연쇄, 급상승 스파이크와 냉각 잔열, 6개 장치별 고유 과부하 시그니처, 그리고 고부하 상태에서 블랙월(Blackwall) 너머 알트 커닝햄(Alt Cunningham)의 잔상이 비쳐 보이는 연출을 하나의 순수 Metal GPU 파이프라인으로 통합한다.

### 목표

1. **현실적인 부하 에스컬레이션**: 단일 장치가 한계까지 폭주한 상황(예: CPU 100% + `thermalState == "critical"`)에서도 다중 연쇄 단계를 기다리지 않고 즉각적인 시각 압력을 전달한다.
2. **시간축 물리감**: 부하가 급상승할 때의 점화 충격(스파이크), 임계값 경계 떨림을 막는 히스테리시스, 부하가 해소될 때 잔열이 식어 가는 냉각 감쇠를 제공한다.
3. **6개 장치별 식별성**: `CPU`, `GPU`, `MEM`, `DISK`, `NET`, `PWR` 각 장치가 과부하 원인에 맞는 고유한 사이버펑크 하드웨어 결함 패턴을 표시한다.
4. **알트 커닝햄 잔상 연출**: 고부하·블랙월 균열 상태에서 기존 번들 3D 메시(`Alt.glb`)를 재사용해 알트 커닝햄의 붉은 글리프 잔상을 배경 깊이층에 노출하되, 소프트웨어 업데이트 연출과 혼동되지 않게 격리한다.
5. **무손실 가독성과 GPU 예산 준수**: 모든 숫자 판독치의 대비와 정지 상태를 보호하고, Swiftal `0.26.1`의 0 레이아웃·0 메인 스레드 타이머·숨김 0 바이트 불변 조건을 유지한다.

### 범위 밖

- **DEM(Deus Ex Machina) 테마**: DEM의 태엽 폭주(`HistoryPace.runaway`)와 기계식 베이 연출은 이 명세에서 다루지 않는다. 단, `ICE Shield` 설정 저장 키(`iceShield`) 공유 경계는 유지한다.
- **소프트웨어 업데이트 연출(`UpdateSignal`, `UpdateIntake`) 변경**: 실제 업데이트가 진행되는 동안의 알트 등장·큐브 설치 흐름은 변경하지 않는다. 이 명세는 부하 잔상과 업데이트 연출 사이의 배타 규칙만 정의한다.
- **Swiftal 셰이더 코어 확장**: 이 명세의 Phase 1은 고정 버전인 Swiftal `0.26.1` 공개 API를 기준으로 작성한다. Swiftal 셰이더 확장이 필요한 항목은 Phase 2 선택 과제로 분리한다.

---

## 2. 현재 `v1.23.0` 구현 기준선과 5가지 공백을 확인했다

아래 표는 `v1.23.0` (`693c5cd`) 소스를 직접 읽어 확인한 현재 동작이다(`[소스 확인]`, 실행·측정하지 않음).

| 영역 | 현재 구현 (`[소스 확인]`) | 근거 위치 |
| --- | --- | --- |
| `ICE Shield` 배율 | `.seal` `0×`, `.damp` `0.5×`, `.standard` `1.0×`, `.raw` `1.65×`. 장식 VFX만 스케일하고 숫자와 결함 색상은 유지한다. | `CydeckMenu/OverloadCascade.swift:7-28` |
| 다중 연쇄 단계 | `OverloadCascade.devices`는 `[.cpu, .gpu, .memory, .disk, .network]` 5종만 집계한다. `stage = min(4, faulted.count)`다. | `CydeckMenu/OverloadCascade.swift:33-61` |
| 연쇄 VFX 예산 | `cornerEmbers`는 `stage >= 2`, `rimArcs`와 `fury`는 `stage >= 3`, `blackwall`과 `impact`는 `stage >= 4`에서만 켜진다. | `CydeckMenu/OverloadCascade.swift:98-124` |
| 변형 점수·결함 | `SystemStrain`은 CPU/GPU `85%`/`95%`, `thermalState` `serious`/`critical`, `memory.pressure` `warning`/`critical`, Disk `< 5 GiB`, Net `500/900 MB/s`로 결함을 판정한다. `battery`와 `systemWatts`는 결함 계산에 없다. | `CydeckMenu/CyberStrain.swift:65-153` |
| CRT·광과민 제한 | `CRTImpactLimiter`는 `.critical` 또는 `.cyberpsychosis` 진입 에지에서만 최소 `2.0 s`(`<= 0.5 Hz`) 간격으로 `.impact`를 허용한다. `tearRect`는 컷어웨이 사각형 안으로 글리치를 제한한다. | `CydeckMenu/CRTTransition.swift:125-221`, `CydeckMenu/PanelHost.swift:1951-1988`, `CydeckMenu/Theme.swift:274-276` |
| 다이 과부하 드로잉 | 모든 결함 다이가 동일한 `.ember`(amber→fury), `.arc`(cyan→fury), `.jitterOutline`(cyan/danger)을 사용한다. | `CydeckMenu/SwiftalMacSchematic.swift:113-231` |
| 알트 3D 자산 | `Alt.glb` 메시(`.body`, `.hair`, `.outline`, `.upperArm`, `.hand`)와 `UpdateRelief`의 `ReliefInk.anchoredGlyphs` + `glyphMotion = .tremor`가 이미 번들되어 있다. | `CydeckMenu/UpdateModel.swift:6-163`, `CydeckMenu/UpdateRelief.swift:64-282` |
| HUD·프레임 정책 | 열린 CYDECK 패널은 평시 `.capped(30)`, 전환·시프트 중 `.capped(60)`을 사용한다. Minimal HUD는 베젤 과부하를 그린다. | `CydeckMenu/PanelHost.swift:899-917`, `CydeckMenu/SwiftalOverlayHUDView.swift:259-273` |

### 확인된 5가지 공백

1. **단일 장치 폭주의 시각 압력 부재**: CPU 100%와 `thermalState == "critical"`이 동시에 발생해도 `faulted.count == 1`(`stage == 1`)에 머물러 `cornerEmbers == 0`, `rimArcs == 0`, `fury == 0`, `blackwall == 0`이 된다.
2. **장치별 시각 구분 부재**: CPU 발열 폭주, GPU 셰이더 과부하, 메모리 압박/스왑, SSD I/O 포화, 네트워크 폭주가 컷어웨이 위에서 동일한 주황-적색 불티와 아크로만 그려진다.
3. **`PWR`/`BAT` 결함 및 전력 급등 누락**: `Snapshot.battery`와 `Snapshot.sensors?.systemWatts`가 존재하지만(`CydeckCore/Snapshot.swift:118-157`), `OverloadCascade`와 `SystemStrain`이 전력/배터리 위기 상태를 부하 효과에 연결하지 않는다.
4. **시간축 전이(스파이크·히스테리시스·냉각) 부재**: 부하가 `15% -> 95%`로 급등할 때의 순간 점화, 경계값(`84% <-> 86%`) 왕복 시 깜빡임을 막는 히스테리시스, `95% -> 15%`로 떨어질 때의 잔열 냉각 감쇠가 없다.
5. **블랙월 테마와 알트 잔상의 단절**: `CRTScreenEffect.blackwall`이 4단계에서 발동하지만, Cydeck이 이미 보유한 알트 커닝햄 3D 글리프 메시(`Alt.glb`)가 고부하 블랙월 균열과 시각적으로 연결되지 않는다.

---

## 3. 비타협 불변 조건이 모든 효과 설계를 제약한다

모든 부하 VFX 구현체는 아래 불변 조건을 지킨다.

| ID | 요구 사항 | 확인 방법 |
| --- | --- | --- |
| `INV-01` | 구현체는 모든 부하 VFX와 알트 잔상을 `SwiftalHostView` 내부의 순수 Metal 파이프라인으로 반드시 렌더링해야 한다 (MUST). SwiftUI 오버레이나 오프스크린 이미지 캐시를 도입해서는 안 된다 (MUST NOT). | 코드 리뷰, `PanelLifecycleTests`, `SwiftalMetalView` 계층 검사 |
| `INV-02` | 구현체는 연속 부하 애니메이션(불티, 아크, 펄스, 잔열 감쇠, 알트 잔상 페이드)을 GPU에서 반드시 실행해야 한다 (MUST). 구현체는 정상 상태 애니메이션 프레임당 레이아웃 패스를 `0`회로 반드시 유지해야 한다 (MUST). 구현체는 메인 스레드 반복 애니메이션 타이머를 추가해서는 안 된다 (MUST NOT). | `PanelHost` 메트릭 `layoutDrivenFrames` 증가 0 검증 테스트 |
| `INV-03` | `HighLoadPolicy`가 CPU 100%에서 프로세스 스캔을 감속하더라도, 구현체는 CPU 부하를 이유로 부하 VFX 애니메이션을 끄거나 열화해서는 안 된다 (MUST NOT). | `HighLoadResponsivenessTests` |
| `INV-04` | 창이 닫히거나 가려져 `SwiftalHostView.retire()`가 호출되면, 구현체는 알트 잔상 3D 메시를 포함한 모든 재생성 가능 GPU 리소스를 `0 bytes`로 반드시 해제해야 한다 (MUST). | `PanelLifecycleTests` GPU 할당 바이트 0 검증 |
| `INV-05` | 구현체는 `NSLock`, `OSAllocatedUnfairLock`, `DispatchQueue`, `Thread`를 사용하지 않고 Swift Concurrency(MainActor 또는 actor)만 반드시 사용해야 한다 (MUST). | `LockLintTests` |
| `INV-06` | 어떤 부하 단계에서도 구현체는 숫자 판독치(슬롯 값, `PSY`/`OVR` 점수, HUD 수치, 인스펙터 원인 줄) 위에 글리치 찢어짐, 문자 스크램블, 불투명 오버레이를 겹쳐서는 안 된다 (MUST NOT). | 스냅샷 테스트 + `tearRect` 포함 영역 단위 테스트 |

---

## 4. 하이브리드 부하 상태 머신이 단일 폭주·다중 연쇄·시간 전이를 통합한다

이 절은 `[설계 제안]`이다. 기존 `OverloadCascade`의 다중 장치 연쇄 모델을 보존하면서, 단일 장치 폭주 승격, `PWR` 포함, 급상승 스파이크 점화, 히스테리시스, 냉각 잔열 감쇠를 순수 값 타입 상태 머신(`OverloadDynamics`)으로 통합한다.

### 4.1 입력 지표와 `PWR` 결함 편입 규칙

`OverloadCascade`의 감시 대상은 기존 5개 장치에 `.battery`(`PWR`/`BAT`)를 더해 6개로 확장한다. 측정값이 누락(`Snapshot.isAvailable(...) == false` 또는 `nil`)된 항목은 결함 판정에서 제외하며 `0`으로 가정하지 않는다.

| 장치 | `.warning` 조건 (`[설계 제안]`) | `.critical` 조건 (`[설계 제안]`) | 비고 |
| --- | --- | --- | --- |
| `CPU` | `cpu.usagePercent >= 85` 또는 `thermalState == "serious"` | `cpu.usagePercent >= 95` 또는 `thermalState == "critical"` | 기존 `SystemStrain` 유지 |
| `GPU` | `gpu.usagePercent >= 85` | `gpu.usagePercent >= 95` | 기존 `SystemStrain` 유지 |
| `MEM` | `memory.pressure == "warning"` 또는 `memory.usedPercent >= 88 && swapUsedBytes > 0` | `memory.pressure == "critical"` | 스왑 활성 보조 신호 반영 |
| `DISK` | `availableBytes < 15 GiB`(`PanelWarning.lowDiskFloor`) 또는 합산 처리량 `>= 1.5 GB/s` | `availableBytes < 5 GiB` 또는 합산 처리량 `>= 3.0 GB/s` | 공간 부족 + I/O 포화 통합 |
| `NET` | 송수신 합산 `>= 500 MB/s` | 송수신 합산 `>= 900 MB/s` | 기존 `SystemStrain` 유지 |
| `PWR` | 배터리 `<= 15%`(비충전) 또는 `systemWatts >= powerWarnWatts` | 배터리 `<= 7%`(비충전) 또는 `systemWatts >= powerCritWatts` | AC 데스크톱은 `systemWatts`만 평가 |

> **값 확인 메모**: `powerWarnWatts` / `powerCritWatts`는 Mac 폼팩터별 TDP 편차가 크다(MacBook Air ~20–30 W, MacBook Pro ~70–140 W, Mac Studio/Pro ~150–300 W). 구현 전에 `HardwareProfile`별 기준 테이블 확정이 필요하며, 초기 안전 기본값은 `MacAnatomyLayout.factor` 기준 표(Air `25 W / 35 W`, Pro `65 W / 95 W`, Mini `45 W / 70 W`, Studio/Pro `120 W / 180 W`)로 제안한다(`[설계 제안]`, 실측 전 추정치).

### 4.2 하이브리드 유효 단계(`effectiveStage`) 계산

다중 연쇄 단계(`cascadeStage = min(4, faulted.count)`)와 단일 장치 폭주 승격(`runawayStage`)을 결합해 최종 시각 단계 `effectiveStage ∈ {0, 1, 2, 3, 4}`를 계산한다.

```text
cascadeStage = min(4, faultedDevices.count)

singleRunaway =
  any device d where fault(d) == .critical
  AND sustainedCriticalDuration(d) >= 4.0 s
  AND (thermalState == "critical" OR memory.pressure == "critical" OR strain.score >= 90)

extremeRunaway =
  singleRunaway
  AND (sustainedCriticalDuration(d) >= 12.0 s AND strain.score >= 95)

runawayStage =
  extremeRunaway ? 3 :
  singleRunaway  ? 2 :
  (faultedDevices.count == 1 && anyCritical) ? 1 : 0

effectiveStage = max(cascadeStage, runawayStage)
```

이 규칙의 핵심은 역할 분리다.

- **단일 장치 폭주**는 최대 `effectiveStage = 3`까지만 승격한다. 따라서 CPU 하나가 100% + 발열 치명 상태로 지속되면 2단계 코너 불티와 3단계 `fury` 맥박·림 아크·알트 잔상 침투가 모두 작동한다.
- **총체적 붕괴 진입 조건**: 상태 머신은 4개 이상 장치가 동시에 결함 상태일 때만 `effectiveStage = 4`(Total Meltdown / Blackwall Breach)로 반드시 진입해야 한다 (MUST). 단일 장치 과부하가 전체 시스템 붕괴로 과장되는 것을 막는다.
- **확인 방법**: `OverloadDynamicsTests`에서 단일 CPU `100%` + `thermalState="critical"` 0초/4초/12초 시퀀스가 `effectiveStage` `1 -> 2 -> 3`으로 승격하고 `4`에는 도달하지 않음을 검증한다.

### 4.3 히스테리시스와 최소 체류 시간

임계 경계(예: CPU `84% <-> 86%`)에서 시각 효과가 초당 여러 번 켜졌다 꺼지는 깜빡임을 막기 위해 상승은 즉시, 하강은 히스테리시스와 체류 시간으로 지연한다.

1. **상승(Attack)**: 입력 조건이 더 높은 `effectiveStage`를 요구하면 구현체는 지체 없이 다음 샘플에서 즉시 상위 단계로 반드시 전환해야 한다 (MUST).
2. **하강(Release) 히스테리시스**: 단계를 낮추려면 백분율 지표는 진입 임계값보다 `5%p` 이상 낮아야 하고(예: `85% -> 80%`, `95% -> 90%`), `strain.score`는 구간 하한보다 `5 pt` 이상 낮아야 한다.
3. **최소 체류 시간(Dwell)**: 각 단계는 진입 후 최소 `2.5 s` 동안 하위 단계로 강등되지 않는다. 단, 사용자가 `ICE Shield`를 `.seal`로 바꾸거나 `Reduce Motion` / `Low Power Mode`를 켜면 구현체는 체류 시간을 무시하고 효과를 즉시 반드시 정지해야 한다 (MUST).
4. **확인 방법**: `OverloadDynamicsTests.hysteresisPreventsBoundaryChatter`에서 `84% <-> 86%` 10회 왕복 입력에 단계 전환이 1회만 발생함을 검증한다.

### 4.4 급상승 스파이크 점화(Spike Ignition)와 냉각 잔열(Cooldown Afterglow)

정상 상태 단계 외에 두 개의 일회성 GPU 시간축 이벤트를 둔다. 두 이벤트 모두 시작 시각(`epoch: Double`, `GPUMotionClock.now()`)만 전달하고 진행률은 GPU 셰이더 또는 `SpatialTransition` 타임라인이 계산한다.

#### 스파이크 점화(`SpikeEvent`)

- **발동 조건**:
  - 직전 샘플 대비 `Δstrain.score >= +20`이면서 신규 `strain.score >= 60`, 또는
  - 단일 장치 이용률이 1샘플 간격 안에 `+35%p` 이상 급등해 `.warning`/`.critical`에 진입, 또는
  - `effectiveStage`가 `0/1 -> 2+` 또는 `2/3 -> 4`로 상승.
- **표현**:
  - 발동 장치 다이 중심에서 짧은 `.shockwave`(`0.45 s`, 장치 고유색)와 `PanelTransitionChannel.overload` Sandevistan 잔상(`0.25 s`)을 실행한다.
  - `.critical` 또는 `effectiveStage >= 3` 진입 스파이크는 `CRTImpactLimiter`(`>= 2.0 s` 쿨다운) 통과 시에만 `.impact` 플래시와 알트 잔상 펄스를 동반한다.
- **속도 제한**: 구현체는 동일 장치의 스파이크 점화를 최소 `3.0 s` 간격으로 반드시 제한해야 한다 (MUST). 구현체는 전역 `.impact` 플래시를 WCAG 2.3.1 기준 `<= 0.5 Hz`(`2.0 s`) 이하로 반드시 제한해야 한다 (MUST).

#### 냉각 잔열(`CooldownAfterglow`)

- **발동 조건**: `effectiveStage`가 `>= 2`에서 하위 단계(`0` 또는 `1`)로 강등되거나, 개별 장치가 `.critical`에서 `.none`으로 해소될 때.
- **표현**:
  - **다이 열잔광**: 해당 장치의 열 후광과 엠버 강도가 즉시 `0`으로 끊기지 않고 GPU 타임라인 `1.4 s`(ease-out) 동안 `amber -> muted cyan -> 0`으로 식는다.
  - **배경 그리드 및 림**: `z = -36` 그리드 열기와 베젤 림 색조가 `1.0 s` 동안 원래 시안 톤으로 회귀한다.
  - **알트 잔상 소멸**: 노출 중이던 알트 커닝햄 잔상이 `1.5 s` 동안 `opacity -> 0`과 함께 상방 `-6 pt` 미세 부유 후 완전히 사라진다(`Surface3D` GPU `SpatialTransition`).
- **중단 규칙**: 냉각 도중 다시 부하가 상승하면 구현체는 냉각 타임라인을 즉시 취소하고 새 상승 단계로 반드시 전환해야 한다 (MUST).
- **확인 방법**: `OverloadDynamicsTests`에서 `stage 3 -> 0` 강등 시 `cooldownEpoch`가 기록되고 `1.5 s` 후 만료되며, `0.4 s` 시점 재상승 시 즉시 취소됨을 검증한다.

---

## 5. 4단계 에스컬레이션 매트릭스와 `ICE Shield`가 모든 표면을 일관되게 제어한다

모든 시각·청각 효과는 `effectiveStage`와 `ICEShieldLevel`(`.seal` `0×`, `.damp` `0.5×`, `.standard` `1.0×`, `.raw` `1.65×`)의 곱으로 스케일한다. 숫자 판독치, 결함 색상, `PSY`/`OVR` 게이지, 인스펙터 원인 줄은 모든 `ICE Shield` 단계에서 변경하지 않는다(`OverloadCascade.swift:4-6` 계약 유지).

### 5.1 단계별 표면 매트릭스 (`ICE = .standard` 기준, `[설계 제안]`)

| 항목 | Stage 0 (정상) | Stage 1 (국소 결함) | Stage 2 (이중 연쇄 / 단일 폭주) | Stage 3 (전신 과부하 / 장기 폭주) | Stage 4 (총체적 붕괴 · 4장치+) |
| --- | --- | --- | --- | --- | --- |
| **Main Panel 컷어웨이 (`Z0`)** | 평시 열 후광만 표시 | 해당 다이 고유 시그니처 불티(`1.0×`) | 다이 시그니처(`1.1×`) + 다이 간 브리지 아크 1개 + 리더 지그재그 + `.jitterOutline` | 다이 시그니처(`1.2×`) + 체인 브리지 아크 + `tearRect` 글리치 `0.28` | 전체 쌍 브리지 아크 + `tearRect` 글리치 `0.45` + SoC EMP `.shockwave` |
| **Main Panel 베젤 · 그리드** | 시안 림 `35%`, 그리드 열 `0` | 앰버/크림슨 림, 그리드 열 `0.35` | 코너 `.ember` 4개, 그리드 열 `0.55` | 코너 `.ember` 4개 + 상단 림 `.arc` 2개 + `furyVignette 0.55`, 그리드 열 `0.85` | 코너 `.ember` 4개 + 상단 림 `.arc` 3개 + `furyVignette 0.95` + `blackwall 0.85`, 그리드 열 `1.0` |
| **알트 커닝햄 잔상 (`Main Panel`)** | 미마운트 (`0` 비용) | 미마운트 (스파이크 시에도 없음) | **스파이크 시 일회성 스침** (`0.40 s`, 최고 투명도 `0.14`, 최소 간격 `8 s`) | **심층 배면 투과** (`z = -18`, 상시 `0.10–0.22` 호흡, 글리프 밀도 `0.30`) | **블랙월 균열 현현** (`z = -18`, 상시 `0.24–0.38`, 진입 펄스 최고 `0.48`, 글리프 밀도 `0.48`) |
| **X-Ray HUD** | 평시 미니어처 | 결함 다이 미니어처 불티 | 미니어처 다이 시그니처 + 상단 림 불티 | 베젤 코너 불티 2개 + 림 펄스 + 컷어웨이 뒤 **알트 양손 윤곽 미광(`<= 0.14`)** | 코너 불티 4개 + 상단 림 아크 1개 + `fury 0.45` + **알트 양손 윤곽(`<= 0.22`)** |
| **Minimal HUD** | 평시 | 림 색상 변화만 | 베젤 코너 불티 4개 | 코너 불티 4개 + 상단 림 아크 1개 | 코너 불티 4개 + 상단 림 아크 2개 + 림 크림슨 맥동 (알트 잔상 없음) |
| **`CyberSound` (사운드 ON 시)** | 무음 | 무음 | 스파이크 진입 시 저음 릴레이 틱(옵션, 쿨다운 `6 s`) | 기존 `.warning` 1회 (쿨다운 `8 s`, 상승 에지 전용) | 블랙월 저주파 드롭 + `.warning` (쿨다운 `10 s`, 상승 에지 전용) |

### 5.2 `ICE Shield` 단계별 게이트 규칙

| `ICE Shield` | 배율 | 다이/베젤 VFX | `fury` / `blackwall` / `.impact` | 알트 커닝햄 잔상 |
| --- | ---: | --- | --- | --- |
| `.seal` (차단) | `0.00×` | 없음 (`0` 드로잉) | 없음 | **완전 차단** (미마운트) |
| `.damp` (완충) | `0.50×` | 강도·글로우 `0.5×` | `fury`/`blackwall` `0.5×`, `.impact` 비활성 | Stage 2–3 차단, Stage 4에서만 정적 깊이 미광(`<= 0.14`) |
| `.standard` (표준) | `1.00×` | 5.1 표 그대로 | 5.1 표 그대로 | 5.1 표 그대로 (최고 `0.48`) |
| `.raw` (직결) | `1.65×` | 강도 `min(1.99, base × 1.65)` | `min(1.0, base × 1.65)` | 밀도 `min(0.62, base × 1.3)`, **투명도 상한 `0.52` 고정** |

- `.raw`에서도 구현체는 알트 잔상의 최종 알파가 `0.52`를 초과하게 해서는 안 된다 (MUST NOT). `z = 0` 카드의 가독성과 시각 계층을 지키기 위해서다.
- **확인 방법**: `OverloadVFXTests`에서 4개 `ICE` 레벨 × 5개 `effectiveStage` 조합의 단조 증가성(non-decreasing)과 `.seal == 0`, `.raw` 알파 `<= 0.52` 상한을 검증한다.

---

## 6. 6개 하드웨어 장치는 결함 원인에 맞는 고유 시각 시그니처를 가진다

기존 `SwiftalMacSchematic.gpuFaults`는 모든 결함 다이에 동일한 주황-적색 `.ember`와 시안-적색 `.arc`를 그린다(`CydeckMenu/SwiftalMacSchematic.swift:177-231`). 이 명세는 각 하드웨어의 물리적 과부하 특성을 즉시 판독할 수 있도록 6개 장치별 시그니처를 분리한다(`[설계 제안]`).

| 장치 | 결함 메타포 | 전용 색상 쌍 (Primary → Secondary) | Phase 1 구현 (Swiftal `0.26.1` 기존 이펙트) | Phase 2 확장 (선택 셰이더) | 숫자/텍스트 보호 규칙 |
| --- | --- | --- | --- | --- | --- |
| **`CPU`** | 열 플라즈마 폭주 · P/E 코어 과열 | `#FFB000` (amber) → `#FF2A3D` (fury) | P/E 코어 분할 영역에 고속 `.ember`(speed `1.9–2.4`) + SoC 외곽 `.pulse` 열호흡(`1.0 s`) + 코어 간 `.arc` | 열 아지랑이 굴절(heat shimmer) | P/E 코어 스텐실 문자와 CPU 슬롯 숫자는 `z = 0` 전면 유지 |
| **`GPU`** | 셰이더 파이프라인 과부하 · 색수차 스캔 찢어짐 | `#FF63BF` (magenta) → `#35F6FF` (cyan) | 다이 외곽 `.jitterOutline`(마젠타/시안) + ANE 노드 고속 점멸 + `tearRect` 내 수평 주사선 `.scanline`(고속) | 다이 내부 타일 프리즘 분할(block prism split) | 컷어웨이 `tearRect` 밖 슬롯 숫자에 색수차 누출 금지 |
| **`MEM`** | 페이지 압박 · 스왑 버퍼 범람 | `#FCEE09` (yellow) → `#FF63BF` (magenta) | 다이 경계 `.stripes`(대각 압축 패턴, 속도는 `compressedBytes` 비례) + MEM→SSD 스왑 트레이스 맥동(`.pulse` + 이동 닷) | 16진수 덤프 글리프 밀집 오버플로 | 스왑 선은 보드 내부 경로만 사용, MEM 슬롯 텍스트 미접촉 |
| **`DISK`** (`SSD`) | 블록 I/O 포화 · 섹터 읽기/쓰기 버스트 | `#FFB000` (amber) → `#E2E6FF` (white-hot) | 다이 가장자리에서 리더선을 따라 왕복하는 고속 패킷 점(`.sparks` 방향성 대시) + 공간 부족(`< 5 GiB`) 시 붉은 경고 경계 맥동(`.pulse`) | 섹터 링 스윕 셰이더 | SSD 온도·용량 숫자 영역 침범 금지 |
| **`NET`** | 패킷 폭풍 · EMP 고주파 방전 | `#35F6FF` (cyan) → `#607FFF` (electric blue) | 포트 LED 도트에서 바깥 섀시 벽으로 뻗는 다중 고주파 `.arc`(speed `2.8`) + 빠른 스파클(`.sparks`, speed `2.4`) | 고주파 전파 파문(RF ripple) | `↓`/`↑` 속도 숫자 스트림(`GPUNumericStream`) 미간섭 |
| **`PWR`** (`BAT`) | 전력 레일 과부하 · 전압 강하(브라운아웃) | `#39FFAA` (surge green) → `#FF3052` (critical rim) | 고전력(`systemWatts` 급등) 시 커패시터 방전 `.arc`(green→white) + 저배터리(`<= 15%`) 시 불규칙 전압 흔들림(`.pulse` 저주파 `0.7 Hz`, 저휘도) | 레일 전압 노이즈 밴드 | 배터리 `%`·잔여 시간·와트 수치는 항상 100% 불투명 유지 |

- 두 개 이상의 장치가 동시에 결함 상태일 때 다이 간 연결 브리지 `.arc`의 색상은 출발 장치의 Primary 색에서 도착 장치의 Primary 색으로 보간하여 어느 두 장치가 연쇄 중인지 한눈에 읽히게 한다.
- **확인 방법**: `MacAnatomyAndCRTHostTests`에 6개 장치 단독 결함 스냅샷 테스트 6종을 추가해, 각 장치의 `GPUEffectDescriptor.kind`와 `(color, secondaryColor)` 쌍이 서로 다름을 단언한다.

---

## 7. 고부하 블랙월 균열에서 알트 커닝햄의 잔상이 배면 깊이층에 노출된다

이 절은 `[설계 제안]`이다. Cydeck이 이미 보유한 알트 커닝햄 3D 글리프 메시(`CydeckMenu/Resources/Alt.glb`, `UpdateModel.swift`, `UpdateRelief.swift`)를 재사용해, 고부하 상태에서 블랙월이 얇아지며 알트의 붉은 낱자 잔상이 UI 뒤쪽으로 스며드는 연출을 정의한다.

### 7.1 소프트웨어 업데이트 연출과 혼동하지 않도록 4가지 경계를 고정한다

사용자가 부하 잔상을 새 업데이트 도착으로 오인하지 않도록 경계가 필요하다. 구현체는 아래 4가지 시각·상호작용 경계를 반드시 지켜야 한다 (MUST).

1. **큐브·입력 차단 금지**: 구현체는 부하 잔상에 회전하는 푸른 큐브(`UpdateCube`), 화면 조각 흡수(`ParticleAttraction`), 설치 히트 영역(`update.install`), 입력 점유(`ownsInput`)를 포함해서는 안 된다 (MUST NOT). 구현체는 잔상 레이어의 `Transform3D.interactive`를 항상 `false`로 반드시 유지해야 한다 (MUST).
2. **상호 배타 규칙**: `state.altUpdate`가 활성 상태(`isGathering || artworkPhase != nil || ownsInput`)이면 구현체는 부하 알트 잔상을 즉시 반드시 비활성화(미마운트)해야 한다 (MUST). 잔상의 3D 식별자는 `"overload.altRelief"`(Viewport3D)와 `"overload.altFigure"`(Scene3D)를 사용해 업데이트의 `"update.relief"` / `"update.figure"`와 분리한다.
3. **붉은 단색 글리프 + 무면(Void-Preserving) 재질**: 업데이트의 준비 완료 포즈는 노출면에 붉은 얇은 면(`glyphSurfaceOpacity = 0.49`)과 푸른 큐브 반사광(`UpdateRelief.blue`)을 켠다(`CydeckMenu/UpdateRelief.swift:274`, `111`). 반면 부하 잔상은 `glyphSurfaceOpacity = nil`로 두어 **입자 사이의 틈을 100% 투명하게 유지**하고, 큐브 반사광(`blue`)을 제외한 순수 크림슨-블랙월 색조(`#FF2B41` / `#990B21`)만 사용한다.
4. **배면 깊이층(`z = -18`) 고정**: 업데이트 알트는 `zIndex(3)` 최전면에 뜨지만(`CydeckMenu/SwiftalMainPanelView.swift:481`, `489`), 부하 잔상은 `PanelSpatial.gridLayer`(`z = -36`)와 `content(collaboration)`(`z = 0`) 사이의 배면 깊이층(`z = -18`)에 배치한다. 따라서 모든 `Ink.surface` 텔레메트리 카드와 숫자가 항상 알트보다 앞쪽에 놓인다.

### 7.2 Main Panel과 X-Ray HUD의 잔상 노출 3가지 모드

```text
[Stage 0–1]  미마운트 (GPU 정점 0, 드로우콜 0)
     │
     ├─ (Stage 2 + Spike Ignition) ──▶ [모드 A: 잔광 스침 (Subliminal Flicker)]
     │                                  0.40 s 일회성 (0 → 0.14 → 0, ±3 pt 수평 위상 시프트)
     │                                  최소 재발동 간격 8.0 s
     │
     ├─ (Stage 3 지속) ──────────────▶ [모드 B: 심층 투과 (Deep-Layer Bleed)]
     │                                  z = -18 상시 노출, opacity 0.10–0.22 (0.6 Hz 호흡)
     │                                  amount 0.30, glyphMotion = .tremor(0.20, 0.80)
     │                                  마우스 시차(parallax) 연동으로 카드 뒤에서 미세 이동
     │
     ├─ (Stage 4 진입/지속) ─────────▶ [모드 C: 블랙월 균열 (Breach Apparition)]
     │                                  진입 0.60 s 펄스(peak 0.48) → 유지 0.24–0.38
     │                                  amount 0.48, glyphMotion = .tremor(0.32, 0.90)
     │                                  CRTScreenEffect.blackwall(0.85)과 동조
     │
     └─ (Stage 3/4 → 0/1 강등) ──────▶ [냉각 소멸 (Echo Dissolve)]
                                        1.5 s GPU SpatialTransition: opacity → 0, Δy = -6 pt
                                        종료 시 뷰 트리에서 언마운트(GPU 0 바이트 복귀)
```

- **메시 자산 재사용**:
  - **Main Panel**: `UpdateRelief`의 기존 정적 CPU 메시(`UpdateRelief.study` — 큐브 전달 자세가 아닌 중립 정면 상반신 실루엣, `CydeckMenu/UpdateRelief.swift:205`, `361-375`)를 재사용한다. 추가 `.glb` 번들이나 텍스처 로딩이 필요 없다.
  - **X-Ray HUD**: `84 pt` 높이 제약 안에서 가독성을 유지하기 위해, `UpdateRelief.hands` 또는 상단 컷어웨이(`90×84 pt`) 영역 뒤에만 클리핑된 고개·어깨 크롭 실루엣을 `opacity <= 0.22`로 배치한다.
  - **Minimal HUD**: 높이 `48 pt`에 숫자 셀만 밀집해 있으므로 구현체는 Minimal HUD에서 알트 잔상을 렌더링해서는 안 된다 (MUST NOT).
- **시차(Parallax) 연동**: Main Panel의 알트 잔상 레이어가 `PanelSpatial.parallaxViewports`의 시차 오프셋(`CydeckMenu/PanelHost.swift:2187-2209`)을 `0.65×` 비율로 공유하기를 권장한다 (SHOULD). 예외: `Reduce Motion` 활성 시 또는 창 비행(`deck.isFlying`) 중에는 시차를 `0`으로 고정한다. 사용자가 마우스를 움직일 때 `z = 0` 카드 뒤편에서 알트의 윤곽이 미세하게 어긋나며 깊이감이 생긴다.
- **제로 레이아웃 전환 구현**:
  - `Stage`가 잔상 노출 조건에 진입하는 텔레메트리 갱신 틱에서 1회 `render()`로 `Surface3D(id: "overload.altGhost", transform: Transform3D(opacity: 0, interactive: false))`를 마운트한다.
  - 이후 모드 A의 스침(`0 -> 0.14 -> 0`), 모드 C의 진입 펄스(`0.48 -> 0.30`), 냉각 소멸(`current -> 0, Δy = -6`)은 `PanelHost`가 `host.playSpatialTransition(...)`으로 GPU 타임라인에만 위임한다(`CollaborationMotionSlot`과 동일 패턴, `CydeckMenu/PanelHost.swift:1030-1037`).
  - **확인 방법**: `PanelLifecycleTests`와 신규 `AltOverloadGhostTests`에서 (1) `altUpdate` 활성 시 잔상 노드 부재, (2) 모든 잔상 프레임의 `interactive == false`, (3) `layoutDrivenFrames` 증가 0, (4) `retire()` 후 GPU 바이트 0을 검증한다.

### 7.3 에이전트 요청은 알트의 손을 거쳐 계기로 간다

에이전트가 MCP로 측정값을 요청하면 알트의 두 손이 섀시 아래에 나타나 요청과 답을 건넨다. 손은 움직이지 않는다. 머리, 몸, 팔은 그리지 않는다. 부하 경보가 아니므로 떨림(`tremor`)과 펄스가 없고, 업데이트가 아니므로 큐브와 입자 흡수가 없다. 구현은 `AgentRequest.swift`(요청과 시간), `AgentRequestMarks.swift`(경로와 그리기), `AltRequestView.swift`(두 손)에 있다. 손의 메시는 `UpdateRelief.openHands`가 만든다.

| 시각 (한 곳, 초) | 장면 |
| --- | --- |
| `0.00–0.22` | 요청 신호(시안)가 `AGT` 탭에서 알트의 두 손으로 내려온다. 손은 `0.20 s` 동안 나타난다. |
| `0.22–0.38` | 두 손이 빛을 든다. 이 빛만 손을 비춘다. |
| `0.38–0.56` | 빛이 손에서 계기로 간다. 대상이 셋까지면 그 수만큼 나뉜다. 넷 이상이면 손에서 시작한 빛이 무대 전체를 한 번 훑는다. 탭과 모델 배지의 표시는 훑기에 합치지 않는다. |
| `0.56–0.91` | 계기에 모서리 표시가 닫히고 주사선이 한 번 지나간다. |
| `0.91–1.25` | 답(녹색)이 알트의 손으로 돌아온다. |
| `1.25–1.60` | 답이 `AGT` 탭으로 올라가고 손은 사라진다. 계기의 모서리 표시는 `60 s` 남는다. |

- **대기**: `wait_for`가 답을 기다리는 동안 두 손은 빛을 들고 있다. 같은 계기에 새 요청이 오거나 요청이 넷 이상 겹쳐도 대기 표시는 그 답이 올 때까지 남아야 한다 (MUST).
- **겹친 요청**: 한 계기에서 겹친 요청은 첫 신호에서 시작해 마지막 답에서 끝나는 한 장면이다. 훑기도 같다(`AgentRequestMarks.join`).
- **연속 요청**: 겹치거나 이어지는 요청은 한 번의 등장이다. 손은 마지막 답이 떠난 뒤에 사라진다(`AgentRequestMarks.presence`).
- **손의 모양**: 업데이트의 건네는 자세에서 손만 남긴 메시를 쓴다. 엄지는 위에 있고 손등이 보이며 손바닥은 빛을 향한다. 두 손의 높이는 같다. 손목은 서서히 투명해지고 잘린 면이 보여서는 안 된다 (MUST NOT). 손 모양은 빛이 닿기 전에도 밝은 배경과 어두운 배경에서 알아볼 수 있어야 한다 (MUST).
- **자리**: 양쪽 카드 사이의 가운데, 섀시 아래에 온다. 신호는 섀시 위에서 이 가운데로 한 번 꺾인다. 좁은 패널에서는 손목이 카드 사이에서 끝나도록 손을 줄인다. 손은 카드에 닿지 않는다. `z = -18`, 불투명도는 `0.55`이다. 입력은 받지 않는다.
- **비용**: 등장과 퇴장은 레이어 2개의 `SpatialTransition`이다. 요청 하나는 시작, 답, 끝에 장면을 새로 만든다. 그 사이에 요청 때문에 레이아웃이나 타이머가 돌아서는 안 된다 (MUST NOT). 메시는 에이전트가 연결되면 메인 스레드 밖에서 읽는다. 읽기 전에 온 요청은 직선 경로를 쓴다. 진행 중인 요청과 같은 곳을 다시 물으면 처음 신호를 그대로 이어 쓴다.

알트가 나서지 않으면 신호는 `AGT` 탭에서 계기로 곧장 간다.

| 조건 | 요청을 건네는 방식 |
| --- | --- |
| 평온, Stage 1–2 | 알트의 두 손 |
| Stage 3–4 잔상이 떠 있음 | 이미 떠 있는 잔상의 손. 두 번째 알트를 만들지 않고 잔상의 모습도 바꾸지 않는다. |
| 스파이크 스침, 냉각 소멸 중 | 직선 |
| 소프트웨어 업데이트 표시 중 | 직선. 알트는 업데이트에 속한다. |
| `ICE Shield` `.standard`, `.raw` | 알트의 두 손 |
| `ICE Shield` `.damp` | 더 흐린 손 (불투명도 `0.42`) |
| `ICE Shield` `.seal` | 직선 |
| `Reduce Transparency` | 직선 |
| `Increase Contrast`, `Reduce Motion`, 저전력, 정지 단계 | 움직임 없음. 모서리 표시만 남는다. |
| `PROC`·`AGT` 화면, `임플란트` 모드 | 직선. 손이 놓일 자리를 목록이나 숫자가 쓴다. |
| Mac Pro 컷어웨이 | 직선. 섀시가 손을 가린다. |
| X-Ray HUD | 계기의 모서리 표시와 주사선만 그린다. 손이 들어갈 자리가 없다. |
| Minimal HUD | 표시 없음 |

- **활동 파일 확인**: 요청의 움직임을 그리는 패널이 열려 있을 때만 활동 파일을 `0.25 s`마다 확인한다. Deus Ex, 저전력, 움직임을 줄인 화면은 `2 s` 갱신만 쓴다(`AppModel.watchActivity`).
- **확인 방법**: `AgentRequestTests`. Xcode에서는 `Cydeck/Previews.swift`의 `요청 · …` 프리뷰가 실제 패널로 각 장면을 반복한다.

2027-01-01에 이 기능이 없는 `main`(`372c9b6`)과 Release 빌드로 비교했다. 두 빌드의 CYDECK 패널을 나란히 열어 6회 쟀다. CPU는 코어 하나를 100 %로 본 평균이다.

| 상태 | `372c9b6` | 요청 표시 있음 | 차이 (회차별 범위) |
| --- | --- | --- | --- |
| 패널 열림, 요청 없음 | `4.5 %` | `4.3 %` | `-0.2`(`-0.9`–`+0.2`) %p |
| 패널 열림, `6 s`마다 요청 1건 | `4.3 %` | `5.1 %` | `+0.8`(`+0.6`–`+0.9`) %p |
| 패널 닫힘 | `0.4 %` | `0.4 %` | `-0.1`(`-0.1`–`+0.1`) %p |

- **원인**: 요청이 움직이는 동안 패널은 `30 fps` 대신 `60 fps`로 그린다. 두 빌드를 `30 fps`로 고정하면 차이가 `+0.3`(`-0.2`–`+0.7`) %p로 줄어든다. 따라서 `60 fps`의 몫은 약 `0.4 %p`이다. 나머지는 활동 파일 읽기와 요청 장면이 반씩 차지한다. `2 s`마다 요청을 보내면 읽기가 `+0.4`(`+0.2`–`+0.6`) %p, 장면이 `+0.4`(`+0.3`–`+0.6`) %p이다.
- **레이아웃**: 요청 하나에 약 3회 늘어난다. 그 사이에 요청이 더하는 레이아웃은 없다. `2 s`마다 오는 데이터 갱신은 약 `0.35 s` 동안 10회쯤 레이아웃을 실행한다. 이 동작은 `372c9b6`과 같다.
- **메모리**: 5분 동안 요청을 보내는 시험을 한 번 했다. 끝난 뒤 `357 MB`였고 `372c9b6`은 `382 MB`였다. 두 빌드 모두 약 `300`–`390 MB` 사이에서 오르내렸고 계속 늘어나지 않았다.

알려진 한계는 다음과 같다.

- 응답 기록에는 도구 이름이 없다. 한 에이전트가 여러 도구를 동시에 부르면 먼저 나간 답이 다른 요청의 표시도 끝낼 수 있다.
- 에이전트 기록에는 가장 늦은 대기 시한 하나만 있다. 한 에이전트가 `wait_for`를 둘 이상 실행하면 먼저 끝난 대기도 마지막 대기가 끝날 때까지 표시된다.
- 대기가 아닌 요청이 끝나기 전에 같은 대상을 다시 물으면 새 요청이 앞 요청의 자리를 이어받는다. 앞 요청의 답은 따로 표시하지 않는다.
- 오류로 끝난 호출도 녹색 답으로 표시한다. `initialize` 전에 온 호출에는 에이전트 식별자가 없으므로 답을 기다리지 않고 바로 끝난 것으로 표시한다.
- 이전 버전의 Cydeck이 남긴 호출 기록에는 초 단위 시각만 있다. 이때는 같은 초에 먼저 나간 답이 새 요청을 끝낼 수 있다. 새 기록은 `ActivityStore.Call.askedNS`로 구분한다.

---

## 8. Swiftal `0.26.1` 구현은 Phase 1 무확장 범위와 Phase 2 셰이더 확장을 분리한다

현재 고정된 Swiftal `0.26.1`의 공개 API를 직접 확인한 결과(`[소스 확인]`), 핵심 기획의 대부분은 Swiftal 패키지 수정 없이 Cydeck 저장소만으로 즉시 구현할 수 있다.

### 8.1 Phase 1: Cydeck 전용 즉시 구현 (Swiftal `0.26.1` 변경 없음)

| 기능 | 사용하는 Swiftal `0.26.1` API (`[소스 확인]`) | GPU 추가 메모리 | 레이아웃 패스 |
| --- | --- | ---: | ---: |
| 하이브리드 상태 머신 (`OverloadDynamics`) | 순수 Swift 값 타입 (MainActor 샘플 적용 시 1회 평가) | `0 B` | 텔레메트리 갱신 시만 |
| 6개 장치별 시그니처 (색·패턴·속도 분화) | `GPUEffectDescriptor` (`.ember`, `.arc`, `.jitterOutline`, `.pulse`, `.stripes`, `.sparks`, `.scanline`) | `0 B` (기존 프리미티브 스트림) | `0` (연속 프레임) |
| 스파이크 점화 충격파 & 플래시 | `GPUEffectDescriptor(kind: .shockwave, startTime:duration:)`, `CRTTransitionKind.impact`, `CRTScreenEffect.sandevistan` | `0 B` | `0` |
| 냉각 잔열 감쇠 | `GPUEffectDescriptor` 유한 `startTime`/`duration` + `Surface3D` `playSpatialTransition` | `0 B` | `0` |
| 알트 커닝햄 부하 잔상 | `Viewport3D(depthBuffer: .enabled)` + `Scene3D(id: "overload.altFigure")` + `ReliefInk.anchoredGlyphs` + `glyphMotion = .tremor` + `Surface3D(id: "overload.altGhost")` `playSpatialTransition` | 기존 `Alt.glb` 정적 CPU 메시 공유 (`retire()` 시 GPU `0 B`) | `0` (연속 프레임) |
| `CyberSound` 스파이크/블랙월 큐 | `CyberSynth` 44.1 kHz 오프라인 PCM 합성 + 캐시 (기존 `CyberSoundEngine`) | 큐당 약 65.5 KiB (`0.38 s`, 16-bit 스테레오 계산치, 비활성 시 미생성) | `0` |

### 8.2 Phase 2: Swiftal 셰이더 확장 (선택 과제, 별도 ADR 필요)

아래 3가지는 Swiftal `0.26.1` `GPUProceduralEffect` / `CRTScreenEffect`에 대응 파라미터가 없어(`[소스 확인]`), 필요 시 Swiftal 저장소에 별도 확장이 필요하다.

1. **장치별 국소 열 아지랑이 굴절(Heat Shimmer)**: `CPU` 다이 위 국소 UV 왜곡은 현재 `CRTScreenEffect.tearRect` 1개 사각형만 지원한다(`RenderScene.swift:642-644`). 다중 국소 왜곡 사각형이 필요하면 Swiftal 포스트패스 확장이 필요하다.
2. **알트 잔상 전용 수평 RGB 스캔라인 찢어짐**: 현재 `Surface3D`는 `Transform3D` 이동·투명도·회전을 지원하지만 메시 단위 글리치 셰이더 파라미터는 없다. Phase 1에서는 `Transform3D` 미세 수평 시프트(`±3 pt`)와 `ReliefInk.glyphMotion = .tremor`로 대체하고, 더 강한 디지털 분해가 필요할 때 `ReliefInk`에 `glitchPhase` 추가를 검토한다.
3. **고부하 프레임 케이던스 적응**: 현재 열린 CYDECK 패널은 평시 `.capped(30)`, `transition != nil`일 때 `.capped(60)`을 사용한다(`CydeckMenu/PanelHost.swift:915`). 패널 호스트가 스파이크 점화(`0.45 s`)와 알트 잔광 스침(`0.40 s`) 구간만 `quicken(until:)` 패턴으로 일시적으로 `.capped(60)`을 적용하고, 지속 과부하(Stage 2–4 정상 상태)에서는 `.capped(30)`을 유지하기를 권장한다 (SHOULD). 예외: `CYDECK_PANEL_FPS` 환경 변수 오버라이드가 설정된 경우에는 그 값을 우선한다. 지속 과부하에서 60 fps를 강제하면 모니터링 도구가 오히려 CPU/GPU 부하를 가중하기 때문이다(`LOW_LOAD_VISUAL_LANGUAGE.md` 준수).

---

## 9. 접근성과 광과민성 안전 가드레일을 모든 단계 위에 강제한다

| 조건 / 규격 | 요구 사항 | 확인 방법 |
| --- | --- | --- |
| **WCAG 2.3.1 광과민성** | 구현체는 전역 휘도 변화(`.impact`, 스파이크 플래시, 알트 잔상 펄스)를 `2.0 s`당 최대 `1`회(`<= 0.5 Hz`)로 반드시 제한해야 한다 (MUST). 알트 잔광 스침(모드 A)은 별도로 `8.0 s` 최소 간격을 반드시 지켜야 한다 (MUST). | `CRTTransitionTests` + `OverloadDynamicsTests` 타임스탬프 간격 검증 |
| **`Reduce Motion`** | `options.reduceMotion == true`이면 구현체는 모든 동적 불티, 아크, 펄스, 스파이크 충격파, Sandevistan, `furyVignette`, `blackwall`, 알트 잔상을 반드시 비활성화해야 한다 (MUST). 정적인 결함 테두리 색상과 `z = -36` 그리드 색상 변화만 유지한다. | `OverlayHUDTests`, `MacAnatomyAndCRTHostTests` Reduce Motion 스냅샷 |
| **`Increase Contrast`** | `options.increaseContrast == true`이면 구현체는 글로우, 엠버, 아크, 비네트, 알트 잔상을 모두 제거하고 결함 다이에 `2 pt` 실선 테두리만 반드시 표시해야 한다 (MUST). | `MacAnatomyAndCRTHostTests` Increase Contrast 스냅샷 |
| **`Reduce Transparency`** | `options.reduceTransparency == true`이면 `WindowGlass`가 불투명 배경으로 전환되므로, 구현체가 `z = -18` 알트 잔상의 투명도를 `0`으로 설정해(미마운트) 불투명 표면과 겹치지 않게 하기를 권장한다 (SHOULD). 예외: `Z0` 컷어웨이 내부 전용 표시 옵션을 향후 별도 추가하는 경우는 제외한다. | `DisplayOptions.gutterEffects` 연동 테스트 |
| **`Low Power Mode`** | `lowPower == true`이면 CYDECK은 평면 2D 저전력 뷰(`SwiftalLowPowerPanelView`, `SwiftalLowPowerHUDView`)로 전환한다(`CydeckMenu/SwiftalMainPanelView.swift:443`, `CydeckMenu/SwiftalOverlayHUDView.swift:79`). 구현체는 저전력 모드에서 모든 부하 VFX와 알트 잔상을 반드시 중단해야 한다 (MUST). | `PanelLifecycleTests` Low Power 전환 테스트 |
| **사운드 무음 준수** | `CyberSoundPlayer.shared.isEnabled == false`이거나 패널/HUD가 모두 숨김 상태이면 구현체는 부하 경고 사운드를 재생해서는 안 된다 (MUST NOT). | `CyberSoundTests` |

---

## 10. 단계적 구현 로드맵과 검증 계획으로 리스크를 통제한다

### 단계별 구현 순서

1. **Step 1 — 순수 모델(`OverloadDynamics`) 구축**: `OverloadCascade.swift` 확장 또는 신규 `OverloadDynamics.swift`에 6장치 결함(`PWR` 포함), 단일 폭주 승격, 히스테리시스(`5%p` / `2.5 s` 체류), 스파이크 점화, 냉각 잔열 타임라인을 순수 값 타입(시계 주입)으로 구현하고 단위 테스트를 통과시킨다.
2. **Step 2 — 6장치 시그니처 렌더링**: `SwiftalMacSchematic.swift`에 장치별 색상·패턴 테이블(`DeviceVFXSignature`)과 브리지 아크 색상 보간, 냉각 잔열 감쇠를 적용한다. `PanelHost.swift`에서 스파이크/냉각 epoch를 기록한다.
3. **Step 3 — 알트 커닝햄 부하 잔상 레이어**: `AltOverloadGhostView`를 `SwiftalMainPanelView`(배면 `z = -18`, `UpdateRelief.study` 재사용)와 `SwiftalOverlayHUDView`(X-Ray 컷어웨이 배면)에 연결한다. `altUpdate` 배타 가드와 `Surface3D` GPU `SpatialTransition` 구동을 붙인다.
4. **Step 4 — `CyberSound` 스파이크/블랙월 큐 & 시나리오 검증**: 필요 시 저음 스파이크 틱/블랙월 드롭 큐를 `CyberSynth`에 추가하고, 실기 화면 녹화 및 `PERF-005`/`PERF-006` CPU 점유율을 측정한다.

### 검증 기준

| 검증 항목 | 수준 | 통과 기준 |
| --- | --- | --- |
| `OverloadDynamicsTests` (신규) | 테스트 | 단일 폭주 승격(최대 3), 다중 4장치 붕괴(4), 히스테리시스, 스파이크 쿨다운(`>= 3 s`), `.impact` 쿨다운(`>= 2 s`), 냉각 중단/만료 100% 통과 |
| `AltOverloadGhostTests` (신규) | 테스트 | `altUpdate` 활성 시 미마운트, `interactive == false`, `ICE .seal`/Reduce Motion/Increase Contrast/Low Power 미마운트, `.raw` 알파 `<= 0.52`, `retire()` 후 GPU `0 B` |
| 기존 그래픽 회귀 스위트 | 테스트 | `AGENTS.md` 지정 10개 스위트(`CRTTransitionTests`, `CyberStrainTests`, `HighLoadResponsivenessTests`, `LocalizationTests`, `MacAnatomyAndCRTHostTests`, `MenuBarPresentationTests`, `OverlayHUDTests`, `PanelLifecycleTests`, `PanelTests`, `ProcessModuleTests`) 및 `LockLintTests` 전원 통과 |
| CPU/GPU 프레임 예산 | 측정 (`[미측정]`, 구현 후 실측) | Stage 3–4 지속 부하 상태에서 열린 패널 `.capped(30)` 유지, 정상 애니메이션 중 `layoutDrivenFrames` 증가 `0`, 알트 잔상 추가에 따른 유휴/부하 CPU 오버헤드 측정 기록 |
| 실기 시각 검수 | 실행 관찰 (`[미측정]`, 구현 후 캡처) | 6장치 단독 부하, 단일 CPU 폭주, 4장치 붕괴(알트 잔상 포함), 급냉각 시나리오를 실기 영상 캡처해 숫자 가독성과 업데이트 오인 여부를 검수 |
