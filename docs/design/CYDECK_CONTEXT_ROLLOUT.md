# Cydeck 구간 분석 구현 계획

[디자인 개편안](CYDECK_CONTEXT.md) · [상호작용 시안](mockups/cydeck-context.html)

**첫 배포는 P1과 P2**로 묶는다. SYS에서 실제 시각을 기준으로 피크와 압력을 찾고, PROC·AGT까지 구간을 유지한다. 그 시각에 기록하지 않은 작업을 소급해서 보여주지 않는다. 아래 ID는 계획용이며 실제 PR은 생성하지 않았다.

| 순서 | 선행 | 범위 | 병합 전 화면 검토 |
|---|---|---|---|
| P1 | main | 시간별 원본 집계와 조건부 비교 | 데이터 검토 |
| P2 | P1 | SYS와 세 화면의 공통 시간 선택, 현재 복귀, 결측 처리 | 필요 |
| P3 | P2 | PROC의 실행별 보기와 AGT 중복 제거 | 필요 |
| P4 | P3 | 노출 중 관측한 작업 타임라인과 실행 기준선 | 필요 |
| P5 | P2 | 개발 저장 공간과 하드웨어 상세 | 필요 |
| P6 | P5 | 선택한 센서의 구간 기록과 전력 비교 실험 | 필요 |

P3과 P5는 P2에서 별개로 시작할 수 있다. P4와 P6 사이에도 의존성은 없다. 같은 파일을 바꾸는 단계는 최신 흐름에 다시 맞춘 뒤 통합 검증한다. 아래 체크박스는 향후 네이티브 작업에만 해당한다.

## 상태와 데이터의 소유권

**채택안**은 Core에서 한 번 집계하고 패널 호스트가 선택을 소유한다. 대안인 화면별 독립 조회는 탭마다 읽는 마지막 시각이 달라지고, 마운트 해제 시 선택이 사라진다. 현재 한 화면만 마운트하는 구조에서는 선택을 화면 밖에 두는 편이 안전하다.

| 담당 | 제안하는 경계 | 책임 |
|---|---|---|
| CydeckCore | `HistoryWindow.make(points:range:columns:)` | 원본을 읽기 전용으로 집계한다. 각 칸은 시작·끝·지표별 유효 수·전체 수·평균·최고·최악 압력·누락 여부를 갖는다. 조건부 비교는 원본 행을 다시 필터링한다. |
| AppModel | `historyWindow`, `revision` | 저장 큐에서 가시화할 때 한 번 읽고, 이후 수집한 새 표본으로 갱신한다. 읽기와 쓰기의 경계를 직렬화해 같은 행의 이중 삽입을 막는다. 같은 초의 별도 행은 보존한다. |
| PanelHost | `Inspection.live` 또는 `pinned(range, observedThrough, metric, revision)` | 고정 시 창의 불변 사본 하나를 잡는다. 이동 기록에는 동일 사본의 참조와 선택만 넣는다. 새 창, 닫기, HUD 확장에서 정리한다. 이전 사본이 없으면 만료를 알린다. |
| PanelCrumb | `inspection`, 기존 화면·지표·포커스 | 직접 이동과 뒤로 가기의 차이를 보존한다. 늦게 도착한 이전 호스트·이전 선택의 결과는 버린다. |
| Swiftal | 공유 시간축, 숫자, 접근성 값 | 현재와 고정 데이터를 따로 받는다. 입력이 바뀔 때만 선택 정보를 갱신한다. 차트 스트림 갱신으로 전체 패널을 다시 배치하지 않는다. |

[Package.resolved](../../Package.resolved)는 Swiftal **0.14.0**을 고정한다. [ADR 0014](../adr/0014-swiftal-pure-metal-and-gpu-motion.md)와 AGENTS.md에 적힌 0.6.0과 버전 표기가 다르다. 이 기획은 의존성을 변경하지 않으며 현재 패키지에서 기존 SwiftalHostView와 공유 Metal 컨텍스트를 유지한다. HTML은 동작 검토용이다.

추가 시스템 호출, 새 MCP 도구, 4 KiB 응답 변경, 외부 전송, iPhone 동기화 변경은 첫 배포에 포함하지 않는다. 프로세스 이름·명령 인자·경로를 시스템 기록에 합치지 않는다. 새 데이터가 없을 때도 기존 현재 측정과 경보는 정상 동작해야 한다.

## 모든 단계의 공통 검증

1. 각 단계 직전의 통합 브랜치를 먼저 측정한다. [SDD 0001의 CPU 검사](../spec/0001-cyberpunk-panel.md#cpu-check)가 요구하는 기준 커밋과의 비교도 해당 시나리오에 유지한다. 같은 Mac, 배율, 전원, 서명한 Release 구성과 격리한 동일 입력 자료를 쓴다. 10초 예열 후 60초씩 3회, `proc_pid_rusage`의 사용자·시스템 CPU 시간 차이를 실제 경과 시간으로 나눈다.
2. 호스트가 모두 닫혔을 때 평균 **1% 미만**, 열렸을 때 평균 **8% 이하**, 1초 최고 **25% 이하**가 기존 합격선이다. 닫힌 상태에서 일반 프로세스 스캔은 0회다. 허용된 계보 기록 예외만 별도로 확인한다. 수집 누락, PID 교체, 1초 ±20ms를 벗어난 측정은 다시 한다. CPU 측정과 Instruments 추적은 분리한다.
3. 프레임 추적에서 애니메이션에 의한 레이아웃과 메인 스레드 애니메이션 타이머가 모두 0이어야 한다. CPU 100%에서도 모션 품질을 유지한다. 가려짐·잠자기·동작 줄이기를 따르고, 100회 열고 닫은 뒤 재생성 가능한 숨은 호스트 GPU 자원은 0바이트여야 한다.
4. 화면 변경은 320·380pt, 짧은 화면, 한국어·영어, 나머지 지원 언어의 키와 잘림, 대비 증가·투명도 줄이기·동작 줄이기, 키보드·VoiceOver에서 검토한다. 새 포커스 영역은 활성 화면에서만 노출한다. 업데이트가 준비되면 시간축 조작이 차단되고 기존 큐브만 설치를 시작해야 한다.
5. 실제 앱에서 각 단계의 시나리오를 재현해 스크린샷과 측정표를 남긴다. 기능을 끄면 기존 상세 그래프로 돌아가야 한다. 단위·실기·비용 중 하나라도 확인하지 못하면 해당 단계를 완료로 표시하지 않는다.

## P1 · 시간 칸 집계

- [ ] main에서 `Sources/CydeckCore/Store.swift`의 기존 읽기 계약을 사용한다. 새 `HistoryWindow.swift`와 `Tests/CydeckCoreTests/HistoryWindowTests.swift`에 시간 칸의 규칙을 한정한다.
- [ ] 단위 검사에서 1초와 2초 간격 혼합, 같은 초 두 행, 종료 경계의 다음 칸 귀속, 시계 역행, CPU 한 건 누락, 지원하지 않는 GPU, 디스크 캐시 중복을 재현한다. 원본 최악 압력과 모든 칸의 최악 압력이 같아야 한다.
- [ ] 실제 메뉴 앱의 격리된 기록을 대상으로 별도 읽기 검사에서 각 칸의 유효 수와 최대값을 대조한다. 마지막 값이 정상인 칸도 중간에 심각이 있으면 이를 보존해야 한다. MCP 응답은 변경하지 않는다.
- [ ] 공통 CPU 검사를 적용한다. 1,800행과 정리 전 3,600행 입력을 따로 추적하고 메인 스레드 파일 읽기 0회, 새 시스템 샘플 요청 0회를 확인한다.

## P2 · 공통 시간축과 첫 배포

- [ ] P1 후 `Sources/CydeckMenu/`의 `AppModel.swift`, `PanelHost.swift`, `SwiftalMainPanelView.swift`, `SwiftalMacAnatomySection.swift`, `SwiftalSharedComponents.swift`, `SwiftalProcessModuleView.swift`, `SwiftalPanelSections.swift`, `StatusItem.swift`, `Theme.swift` 및 언어별 문자열을 연결한다. HUD와 전환은 기존 공유 요소를 사용한다.
- [ ] `StrataNavigationTests`, `PanelTests`, `LocalizationTests`에 고정 중 새 경보, 같은 화면 경보 이동, ⌘[ 복귀, 설정·닫기·다시 열기, 60분 부분 기록과 빈 상태를 추가한다.
- [ ] 실제 앱에서 15분 기록의 최고 칸을 고른다. SYS → PROC → AGT에서 절대 구간이 같고 당시 자료가 없으면 현재 순위가 보이지 않아야 한다. 현재로 돌아오면 최신값이 나온다. 직접 경보를 누르기 전까지 선택이 바뀌지 않아야 한다.
- [ ] 공통 CPU·모션·GPU 검사를 수행한다. 새 관측 게시 또는 화면 노출 중 늦은 시점부터 실제 표시까지 100ms를 넘으면 실패다. 60fps 촬영과 게시 시각 표식을 대조한다. 320·380pt 화면 검토 후 첫 배포를 판단한다.

## P3 · 현재 관측의 실행 주체

- [ ] P2 후 `CydeckCore/ProcessTree.swift`, `CydeckMenu/OriginPanel.swift`, `SwiftalProcessModuleView.swift`, `SwiftalPanelSections.swift`와 관련 문자열에서 개별 footprint, 코어 수와 귀속을 통일한다.
- [ ] `ProcessTreeTests`, `ProcessModuleTests`에서 같은 루트에 두 세션, 중첩 에이전트, 공유 호스트, 일부 측정, 재사용 PID, 0 분모를 검사한다. 고유 실행의 합과 범주별 합의 차이는 반올림 전 0이어야 한다.
- [ ] 실제 앱에서 같은 에이전트의 두 연결을 열어도 작업 사용량이 두 배로 증가하지 않아야 한다. AGT에서 TRACE로 이동해 동일 신원을 확인하고, 현재 정렬을 바꿔도 선택이 유지되는지 본다.
- [ ] 공통 성능 검사에 세션 8개와 100% CPU 부하를 포함한다. 기존 2·4·6초 정책 밖에서 추가 프로세스 스캔이 1회라도 생기면 실패다. 표본 대조표와 화면 검토를 남긴다.

## P4 · 관측된 작업과 명령 기준선

- [ ] P3 후 `AppModel.swift`, `OriginPanel.swift`, `SwiftalProcessModuleView.swift`, `SwiftalPanelSections.swift`에서 시작한다. `CydeckCore/DurationStore.swift`, `Lineage.swift`의 자격·보존 계약을 유지한다.
- [ ] 첫 실험은 명시적으로 선택한 실행에 한해 노출 중 얻은 관측을 메모리에 최대 15분 보관한다. 마지막 호스트가 닫히면 비우고, 디스크나 원격에 저장하지 않는다. 기존 계보·명령 저장소의 수명은 바꾸지 않는다.
- [ ] `DurationBaselineTests`, `LineageTests`, `OrphanPanelTests`에서 이전 4회와 5회, 실행 중단, 공백 뒤 생존, 종료 미확인, 호출만 있는 경우, 고정 시점에서의 종료 차단을 검사한다.
- [ ] 앱에서 추적 대상 명령의 경과 시간과 기존 기준선을 비교한다. 5회 미만이면 P90이 없어야 한다. 작업을 관측한 뒤 패널과 HUD를 모두 닫고 다시 열면 지난 프로세스 막대가 남지 않아야 한다.
- [ ] 공통 검사와 Allocations로 30분 관측 시 15분을 넘긴 실행 표본 0건, 닫은 뒤 해당 메모리 기록 0건을 확인한다. 타임라인과 종료 확인 화면을 검토한다.

## P5 · 디스크와 장치 상세

- [ ] P2 후 `CydeckCore/DeveloperStorage.swift`, `HardwareSensors.swift`, `CydeckMenu/PanelData.swift`, `SwiftalMacAnatomySection.swift`를 중심으로 최신 보고서와 현재 센서값을 구분한다.
- [ ] `DeveloperStorageTests`, `HardwareSensorsTests`에 같은 읽기 시각, 다른 볼륨, 부분 보고서, 오래된 보고서, P/E 정보가 없는 호스트를 포함한다.
- [ ] 실제 앱에서 루트 볼륨 여유 변화와 최근 스캔의 시각을 대조한다. 실측 1개로는 증감을 그리지 않는다. 저장소를 열기만 해서는 새 폴더 스캔이 발생하지 않아야 한다.
- [ ] 공통 검사에서 DISK를 20회 선택해도 선택이 직접 유발한 저장소 순회와 추가 센서 폴링이 모두 0회여야 한다. 320pt의 긴 볼륨 이름과 미지원 센서 화면을 검토한다.

## P6 · 추가 기록의 가치 검증

- [ ] P5 후 `CydeckCore/SystemSampler.swift`, `HardwareSensors.swift`, `Snapshot.swift`, `Store.swift`, `CydeckMenu/AppModel.swift`에서 전력·열 상태·압축·스왑 변화량을 선택적으로 실험한다. 기본값은 끔이다. 먼저 노출 중 메모리에만 보관한다. 장기 보존은 별도 보존·삭제 정책을 정한 뒤 판단한다.
- [ ] `GPUAndHardwareTests`와 새 적분 검사에서 20W가 유효하게 계속 측정된 180초는 1Wh다. 결측 구간과 카운터 초기화는 건너뛴다. 옛 저장 형식과 4 KiB 응답 예산을 다시 검사한다.
- [ ] 센서 지원 기기에서 독립 전력계와 측정 범위·시각을 맞춰 차이를 기록한다. 전력계와 센서의 측정 경계가 다르거나 오차를 해석할 수 없으면 누적 비교를 보류한다. 미지원 기기에는 0W가 나타나면 안 된다.
- [ ] 공통 성능 검사를 켬·끔으로 비교한다. 요청한 보존 범위를 벗어난 표본이나 신규 디스크 기록이 1건이라도 생기면 실패다. 관측률과 추정치 문구를 검토한다.

## 네이티브 검증 명령

저장소의 [빌드 지침](../../AGENTS.md)에 따라 구현 단계에서 실행한다. 아래는 기존 UI 회귀군에 이동·업데이트·Core 검사를 더한 예다. 각 단계에서 새로 작성한 테스트도 필터에 포함한다.

```sh
eyebuild lock "unit" -- swift test --build-path /Volumes/InternalFast/build/cydeck/unit --filter 'CydeckMenuTests\.(CRTTransitionTests|CyberStrainTests|HighLoadResponsivenessTests|LocalizationTests|MacAnatomyAndCRTHostTests|MenuBarPresentationTests|OverlayHUDTests|PanelLifecycleTests|PanelTests|ProcessModuleTests|StrataNavigationTests|SpatialDepthTests|OrphanPanelTests|SoftwareUpdateTests|UpdatePreparationTests)|CydeckCoreTests\.(HistoryWindowTests|DeveloperStorageTests|DurationBaselineTests|GPUAndHardwareTests|HardwareSensorsTests|LineageTests|ProcessTreeTests|ResponseBudgetTests|ToolCatalogTests)'
```
