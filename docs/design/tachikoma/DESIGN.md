# Cydeck · 타치코마 — Design Environment

## Chosen Direction: 품 (`side`)
- **Tagline**: 흰 여백을 오른쪽에서 감싼 코발트 곡면을 눌러 주 지표를 바꿉니다.
- **Reference Metaphor**: 하나의 중심을 감싸는 비대칭 곡면
- **Rationale**: 흰 여백을 오른쪽에서 감싼 코발트 곡면을 눌러 주 지표를 바꿉니다.

## Structural Layout Profile
- **Navigation**: `floating-toolbar`
- **Surface Treatment**: `inset-grouped`
- **Content Layout**: `master-detail`
- **Viewport Focus**: `immediate-workspace`
## Plain-Language Dial Summary
- **Density**: 55/100
- **Warmth**: 28/100
- **Border Clarity**: 48/100
- **Roundness**: 80/100
- **Motion**: 0/100

## Explicitly Rejected Patterns
- None explicitly tagged

## Generated Platform Artifacts
- SwiftUI Tokens: `.design-env/generated/apple/DesignTokens.swift`
- Xcode Color Sets: `.design-env/generated/apple/Assets.xcassets/`

## Locked Design Tokens

<!-- design-workbench:tokens:start -->
> Single Source of Truth synced from `.design-env/tokens.json`.

### Semantic Color Tokens

| Token | Light | Dark | High-Contrast Light | High-Contrast Dark |
| --- | --- | --- | --- | --- |
| `color.canvas` | `#DFE6F2` | `#151C2B` | `#FFFFFF` | `#050608` |
| `color.surface` | `#FAFBFE` | `#253148` | `#F5F6F8` | `#0E1014` |
| `color.surfaceElevated` | `#E2EDF5` | `#122E49` | `#FFFFFF` | `#181C22` |
| `color.textPrimary` | `#102456` | `#FFFFFF` | `#0A0A0B` | `#FFFFFF` |
| `color.textSecondary` | `#3C596D` | `#B0CEE3` | `#272A30` | `#E2E6EC` |
| `color.border` | `#8FA1B2` | `#567291` | `#4A4F59` | `#8E96A4` |
| `color.borderStrong` | `#1F3C61` | `#A7C9E4` | `#0A0A0B` | `#FFFFFF` |
| `color.accent` | `#103DC0` | `#B4CBFF` | `#0C2E92` | `#C6D7FF` |
| `color.accentForeground` | `#FFFFFF` | `#002545` | `#FFFFFF` | `#050608` |
| `color.danger` | `#B22032` | `#FFBA83` | `#991B1B` | `#FF6B6B` |
| `color.success` | `#006452` | `#76F8CE` | `#14532D` | `#4ADE80` |
| `color.warning` | `#934000` | `#FFB651` | `#854D0E` | `#FACC15` |

### Typography, Spacing, Radius & Motion

| Category | Token | Value |
| --- | --- | --- |
| Typography | `displayFont` | `SF Pro Rounded` |
| Typography | `bodyFont` | `Apple SD Gothic Neo` |
| Typography | `monoFont` | `JetBrains Mono` |
| Typography | `appleDesign` | `rounded` |
| Typography | `size.body / title / display` | `13px / 17px / 19px` |
| Spacing | `xs / sm / md / lg / xl / panelPadding` | `4px / 8px / 14px / 20px / 28px / 18px` |
| Radius | `sm / md / lg / pill` | `8px / 14px / 22px / 999px` |
| Border | `width / strongWidth / focusRingWidth` | `1.5px / 2px / 2px` |
| Motion | `durationFast / Base / Slow` | `60ms / 100ms / 160ms` |
| Motion | `easing / spring` | `cubic-bezier(0.2, 0, 0, 1)` (response `0.08`, damping `0.98`) |
| Motion | `reducedMotionPolicy` | `respect-system-instant-fade` |
<!-- design-workbench:tokens:end -->

## Verification Commands
- Drift check: `design-workbench sync-check --project .`
- Deterministic lint: `design-workbench lint --project .`
