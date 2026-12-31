#if DEBUG
import SwiftUI
@testable import CydeckMenu

// The previews are in the app target, because the canvas links the whole target of a preview at each start. For
// CydeckMenu that takes longer than the 30 s that Xcode waits.
#Preview("요청 · 한 곳", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.one) }
#Preview("요청 · 세 곳", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.three) }
#Preview("요청 · 훑기", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.sweep) }
#Preview("요청 · 대기", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.wait) }
#Preview("요청 · 과부하 중", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.overload) }
#Preview("요청 · 저전력", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.lowPower) }
#Preview("요청 · 동작 줄이기", traits: .fixedLayout(width: 380, height: 722)) { AgentRequestPreview(.still) }
#Preview("요청 · 한 곳 · 폭 320", traits: .fixedLayout(width: 320, height: 722)) { AgentRequestPreview(.one, width: 320) }
#Preview("요청 · 전체 시연", traits: .fixedLayout(width: 380, height: 774)) { AgentRequestPreview() }

#Preview("Load VFX · 인터랙티브 스튜디오", traits: .fixedLayout(width: 396, height: 804)) { LoadVFXStudioCanvas() }
#Preview("실시간 부하 사이클 (0→4→냉각)", traits: .fixedLayout(width: 396, height: 804)) { LoadVFXStudioCanvas(autoCycle: true) }
#Preview("Stage 4 · 블랙월 붕괴 + 알트", traits: .fixedLayout(width: 360, height: 690)) { LoadVFXScenarioCanvas(scenario: .stage4Meltdown) }
#Preview("Stage 3 · CPU 단독 폭주", traits: .fixedLayout(width: 360, height: 690)) { LoadVFXScenarioCanvas(scenario: .stage3CPURunaway) }
#Preview("Stage 4 · Z1 PROC 알트 잔상", traits: .fixedLayout(width: 360, height: 690)) { LoadVFXScenarioCanvas(scenario: .stage4ProcAlt) }
#Preview("Stage 2 · 스파이크 + 알트 스침", traits: .fixedLayout(width: 360, height: 690)) { LoadVFXScenarioCanvas(scenario: .stage2Spike) }
#Preview("업데이트 배타 (Alt + Cube)", traits: .fixedLayout(width: 360, height: 690)) { LoadVFXScenarioCanvas(scenario: .updateExclusion) }
#Preview("X-Ray HUD · Stage 4", traits: .fixedLayout(width: 248, height: 140)) { LoadVFXScenarioCanvas(scenario: .hudXRayStage4) }

#Preview("DEM Option 2 · Interactive Studio", traits: .fixedLayout(width: 360, height: 340)) { DEMBayUnificationHostFactory.makePreviewNSView(.proc, modeBar: true) }
#Preview("DEM Option 2 · Closed (280 pt)", traits: .fixedLayout(width: 360, height: 312)) { DEMBayUnificationHostFactory.makePreviewNSView(.closed) }
#Preview("DEM Option 2 · ALERT (240 pt)", traits: .fixedLayout(width: 360, height: 312)) { DEMBayUnificationHostFactory.makePreviewNSView(.alert) }

#Preview("Deus Ex · B1 + B2 보드", traits: .fixedLayout(width: 360, height: 312)) { DeusExPreviewFixtures.hostPanel() }
#Preview("Deus Ex · 보드 과부하", traits: .fixedLayout(width: 360, height: 312)) { DeusExPreviewFixtures.hostPanel(stressed: true) }
#Preview("Deus Ex · 보드 저전력", traits: .fixedLayout(width: 360, height: 312)) { DeusExPreviewFixtures.hostPanel(lowPower: true) }
#endif
