# ADR 0017 · Physically Buildable Mechanical Coherence Across the Deus Ex Machina Caliber

Status: Accepted on 29 December 2026
Supplements: [DEUS_EX_MACHINA.md](../design/DEUS_EX_MACHINA.md), [DEUS_EX_BOARD.md](../design/DEUS_EX_BOARD.md), [ADR 0014](0014-swiftal-pure-metal-and-gpu-motion.md)
Full Specification: [DEUS_EX_MECHANICAL_COHERENCE.md](../design/DEUS_EX_MECHANICAL_COHERENCE.md)

## Context

Individual instruments in the `Deus Ex Machina` (`PanelAppearance.dem`) theme—such as the 10:1 intermittent-carry core dial (`HistoryCoreDial`), 6-turn fusee (`HistoryFusee`), Scotch-yoke steam engine (`HistoryEngine`), stepped Leibniz drum (`HistoryCalculator`), and aligned stop bar (`HistoryStopBar`)—follow real horological mechanics. However, a Dual-Brain macro/micro audit at commit `f52f776` confirmed structural and kinematic discontinuities across the connecting chassis and gear trains:

1. **Non-coplanar ghost meshing and solid-rim collisions**: `HistoryCaliber` splits rear wheels across `z = -34 pt` and `z = -18 pt` (`Δz = 16 pt`) yet computes `meshPoints(in:)` in 2D without plane equality, firing friction sparks across a 16 pt air gap; 2-fan (`uFanL`/`uFanR`) and 3-fan (`bank`) wheels interpenetrate by `3.8–3.9 pt` on the same plane; `uInT_L`/`uInB_L` clash with same-direction spin against `uCenT`/`uCenB`; `25/30` hubs on `z = -18` float without bridges; and `GPU`/`MEM`/`SSD` tile-interior gears interpenetrate by up to `7.88 pt`.
2. **Core movement Z-gap sparks and stationary barrel teeth**: `HistoryMovement` emits sparks between `z = 0` train wheels and the elevated `z = 8.3` `tens` ring, runs sparks against barrel outer teeth that stay stationary below `100 %`, reverses spark tangents on the E core, and lets the escapement fork graze the balance rim instead of its central impulse roller.
3. **Orphaned prime mover and mixed metaphors**: Neither `PWR` nor `BAT` drives an input arbor into the rear train; `B1 → CPU` rods terminate on cosmetic corner rivets; electrical contact shoes, tungsten filament, spark gaps, and IC pins coexist under steam/horological tiles.
4. **Three-viewport hover shear**: `SwiftalHistoryScreen` tilts only `Viewport3D("history.isometric")` (`±7°` + up to `10 pt` translation) while `history.rail` (outer pods and linkages) and `history.plinth` (lower bay) stay flat, visually detaching bolted pods from the watch on hover.
5. **Disconnected lower-bay power paths and orthogonal axis clashes**: B2 process bay shafts at `z = -2.5` pierce solid lower tiles (`z = -30...-0.35`) and clamp `15.5 pt` in front of the `z = -18` sole bridge; outer-pod linkages dock into unrelated UI wings (`수납` stow latch, `CPU·MEM·DISK` shift gate) and float in empty space during `0.00–0.24 s` unfold; `AGENT` pairs a static vertical worm shaft and X-axis dog clutch directly into the center ruby hub of a Z-axis spur wheel; `ALERT` places its unarmed safety clamp in the middle of row 2's striker trough and lacks a header bell hammer/trip link and plunger `HistoryGlideDrive`; `PROC` lacks steelyard `HistoryGlideDrive` and compresses low-load poise positions together.

## Decision

Adopt a single, physically buildable horological architecture across two phases, preserving pure Swiftal Metal, `0` layout passes/timers during motion, `280 pt` closed panel height, and `PERF-005`/`PERF-006` CPU budgets:

1. **Stepped-Plane Compound Gear Trains (Phase 1)**:
   - Gears mesh and emit friction sparks strictly when coplanar (`a.z == b.z`), pitch-tangent (`abs(gap) <= 0.6 pt`), counter-rotating (`a.forward != b.forward`), and both in motion, using exact pitch-derived radii (`r = teeth * pitch / 2π`).
   - All `z = -34 ↔ z = -18 ↔ z = 0` handoffs occur strictly through coaxial wheel-and-pinion arbors seated on screw-anchored bridges (zero floating hubs).
   - Resolve 2- and 3-fan large backing-wheel interpenetration by staggering adjacent wheels across `z = -34 pt` and `z = -18 pt` with coaxial idlers, preserving their `r ≈ 35 pt` silhouette.
   - Retain existing electrical visual silhouettes (`PWR` filament, `NET` spark gap, copper contacts, 8 `CPU↔MEM/SSD` conductor pins) and formally document them in `DEUS_EX_MACHINA.md` §4.4 as the steam-driven dynamo electrical subsystem.
   - `PWR`/`BAT` feed a main input arbor into the rear train; `HistoryMovement` separates the constant-beat escapement (governor/detent) from the variable-load train, rotates the outer barrel teeth with the train, aligns E-core tangents, and seats the fork on the balance impulse roller.
2. **Marine Chronometer Gimbal Cradle & Unified 6 o'Clock PTO Manifold (Phase 2)**:
   - Unify `B1` + `B2` onto one contoured mainplate suspended inside a stationary outer **Gimbal Cradle** via visible 3- and 9-o'clock **trunnion pins**, turning the `±7°` hover tilt into an authentic gimbal suspension with zero pod shear.
   - Bolt `PROC`, `AGENT`, and `ALERT` permanently to the stationary cradle with one width-invariant conduit topology (`320`/`360`/`380 pt`) terminating at a single **6 o'clock PTO Docking Manifold** (`x = 129, y = 239`) feeding the center `100 pt` bay core (eliminating stow-wing docking and mid-air unfold docking).
   - Move `HistoryProcessBayView` out of the tilting `history.isometric` viewport so B2 process bays dock flat under the same stationary 6 o'clock manifold, with vertical PTO shafts routed behind the tile solids (`z = -18` channel).
   - Fix per-bay kinematics: live header bevel + flowing vertical worm shaft + tangent worm/bevel engagement + permanent return spring + per-agent wheel speeds (`AGENT`); header bell hammer/trip lever + properly placed safety clamp + continuous plunger springs + 5-row `HistoryGlideDrive` (`ALERT`); calibrated steelyard zero-reference, nonlinear poise scale, full-arc tilt, and `HistoryGlideDrive` (`PROC`).

## Alternatives Considered

- **Tilting all three viewports together (`history.isometric` + `history.rail` + `history.plinth`)**: Rejected because tilting `531 pt` tall interactive bays distorts hit-testing and text legibility at `320 pt` widths, whereas a stationary gimbal cradle preserves razor-sharp flat interaction on pods and lower bays while physically motivating the watch caliber's `±7°` tilt.
- **Cosmetic-only tweak (hiding bad sparks and deleting static gears)**: Rejected because it leaves underlying rim interpenetration, floating hubs, orthogonal clutch-to-wheel collisions, and stow-latch linkage docking visibly broken on inspection.

## Consequences

- **Benefits**: Every gear mesh, shaft transition, spark contact, hover tilt, and bay deployment obeys inspectable mechanical laws and can be enforced deterministically by unit tests (`HistoryCaliberKinematicsTests`, expanded `HistoryMovementTests` / `HistoryPlinthTests` / `HistoryProcessBayTests`).
- **Trade-offs**: Rear wheel layouts across 0/1/2/3-fan configurations and B2 tile internal openings must be recalculated from tangent constraints rather than hand-placed UV ratios; live GPU rotors for previously static pod/header gears and animated worm threads must be verified against `PERF-005` (`<= 8 %` avg CPU) using `scripts/measure-cpu.swift`.
- **Rollout Order**: Owner approved executing Phase 1 (upper rear gear train, core movement, and B2 bus coupling) first, followed by Phase 2 (gimbal cradle, unified 6 o'clock PTO docking, and lower bay kinematics).
