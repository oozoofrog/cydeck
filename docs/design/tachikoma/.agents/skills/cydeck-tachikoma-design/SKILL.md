---
name: cydeck-tachikoma-design
description: Apply the locked Cydeck · 타치코마 (품) design environment tokens, anti-slop guardrails, and platform contracts when building or modifying UI and 3D scenes in this repository.
---

# Cydeck · 타치코마 Design Environment Skill

Use this project-specific design environment for every UI or 3D change in **Cydeck · 타치코마**.

## Locked Identity
- **Direction**: 품 (`side`)
- **Metaphor**: 하나의 중심을 감싸는 비대칭 곡면
- **Layout Architecture**: `floating-toolbar` · `master-detail` · `inset-grouped` · `immediate-workspace`
- **Key Accent**: `#103DC0` (Light) / `#B4CBFF` (Dark)
- **Source of Truth**: `.design-env/tokens.json` + `DESIGN.md`

## Platform Consumption Rules
- **Apple Native**: Use `DesignTokens.Colors`, `DesignTokens.Typography` (Dynamic Type), `DesignTokens.Spacing`, and `DesignTokens.Motion.standard(reduceMotion:)`. Load colors from `.design-env/generated/apple/Assets.xcassets`. Never hardcode `Color(hex:)`, `.font(.system(size:))`, or magic fixed `.frame(width:height:)`.

## Explicitly Rejected Patterns
- Avoid generic AI SaaS clichés (purple hero gradients, unrequested cream/terracotta combos, decorative 01/02/03 badges).

## Mandatory Verification Before Finishing UI/3D Changes
1. Run `design-workbench sync-check --project .` to verify `DESIGN.md` matches `.design-env/tokens.json`.
2. Run `design-workbench lint --project .` and resolve all hard-blocking errors.
3. If a legitimate exception is required, record `{ "ruleId", "path", "reason" }` in `.design-env/allowlist.json` and prune unused entries.
