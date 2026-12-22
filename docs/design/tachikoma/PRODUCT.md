# Cydeck · 타치코마 — Product Specification

> Compiled by `design-workbench` on 2026-12-17T12:25:17.984Z.

## 30-Second Value Proposition
숨틈 · 부하가 높아지면 두 곡면 사이의 정밀한 내부가 드러납니다.

## Target Audience & Platforms
- **Audience**: macOS 개발자 · AI 코딩 에이전트 사용자
- **Platforms**: apple
- **Slug**: `cydeck-tachikoma`

## Everyday Feel References
- 큰 곡면과 작은 정밀 부품의 비례
- 평상시에는 감춰진 기계적 긴장
- 세 표시의 길이로 전하는 시선

## Non-Negotiable Product Constraints
- 기체, 얼굴, 눈, 포구, 다리를 직접 묘사하지 않는다.
- 모따기, 네온, 회로, 기록지, 격자형 카드, 원형 게이지를 쓰지 않는다.
- 320pt와 380pt에서 한국어와 영어를 지원한다.

## Real Domain Copy & Stress Cases
- **Primary Action**: 시스템 상태 확인
- **Secondary Action**: HUD
- **Navigation**: 시스템 · 프로세스 · 에이전트
- **Long String Stress Test**: `claude-code ▸ zsh ▸ swift-package ▸ swift-frontend --module-name AIStatsMenu (PID 9104)`
- **Empty State**: 남은 프로세스 없음 — 종료된 에이전트 세션이 남긴 고아 프로세스가 없습니다. 12월 14일 00:40 이후 기록 기준 · 공백 0회
- **Error State**: 알림 권한 필요 — 임계값 도달 알림을 받으려면 시스템 설정 › 알림에서 Cydeck를 허용하세요
