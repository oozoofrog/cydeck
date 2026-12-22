import CoreGraphics
import Foundation
import Swiftal
import Testing
@testable import CydeckMenu

/// Verifies machine-readable design tokens in `docs/design/tokens.json` stay in exact parity with
/// canonical Swift sources and the resolved Swiftal version in `Package.resolved`.
@Suite struct ThemeTokenParityTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func loadTokens() throws -> [String: Any] {
        let url = Self.repoRoot.appendingPathComponent("docs/design/tokens.json")
        let data = try Data(contentsOf: url)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(!root.isEmpty)
        return root
    }

    private func dict(_ object: [String: Any], _ key: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: Any] {
        let value = try #require(object[key] as? [String: Any], "Missing dictionary '\(key)'", sourceLocation: sourceLocation)
        #expect(!value.isEmpty, "Dictionary '\(key)' must not be empty", sourceLocation: sourceLocation)
        return value
    }

    private func double(_ object: [String: Any], _ key: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> Double {
        let number = try #require(object[key] as? NSNumber, "Missing number '\(key)'", sourceLocation: sourceLocation)
        return number.doubleValue
    }

    private func string(_ object: [String: Any], _ key: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
        let value = try #require(object[key] as? String, "Missing string '\(key)'", sourceLocation: sourceLocation)
        #expect(!value.isEmpty, "String '\(key)' must not be empty", sourceLocation: sourceLocation)
        return value
    }

    private func hexColor(_ hex: String) throws -> ColorRGBA {
        let clean = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        #expect(clean.count == 6, "Expected 6-digit hex color, got '\(hex)'")
        let raw = try #require(UInt32(clean, radix: 16), "Invalid hex color '\(hex)'")
        return RGB(hex: raw).rgba
    }

    private func expectColor(_ actual: ColorRGBA, hex: String, _ label: String,
                             tolerance: Float = 0.5 / 255.0,
                             sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = try hexColor(hex)
        #expect(abs(actual.r - expected.r) <= tolerance
                && abs(actual.g - expected.g) <= tolerance
                && abs(actual.b - expected.b) <= tolerance
                && abs(actual.a - expected.a) <= tolerance,
                "\(label): expected \(hex) (\(expected)), got \(actual)",
                sourceLocation: sourceLocation)
    }

    private func expectHex(_ actualHex: UInt32, matches token: String, _ label: String,
                           sourceLocation: SourceLocation = #_sourceLocation) {
        let formatted = String(format: "#%06X", actualHex)
        #expect(formatted == token.uppercased(), "\(label): expected \(token), got \(formatted)",
                sourceLocation: sourceLocation)
    }

    private func expectFloat(_ actual: Double, matches expected: Double, _ label: String,
                             tolerance: Double = 1e-4,
                             sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(actual - expected) <= tolerance,
                "\(label): expected \(expected), got \(actual)",
                sourceLocation: sourceLocation)
    }

    // MARK: - Engine & Package.resolved

    @Test func engineMinVersionMatchesResolvedSwiftalPin() throws {
        let tokens = try loadTokens()
        let engine = try dict(tokens, "engine")
        let minVersion = try string(engine, "minVersion")

        let resolvedURL = Self.repoRoot.appendingPathComponent(
            "Cydeck.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        )
        let data = try Data(contentsOf: resolvedURL)
        let resolved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pins = try #require(resolved["pins"] as? [[String: Any]])
        #expect(!pins.isEmpty)
        let swiftalPin = try #require(pins.first { ($0["identity"] as? String) == "swiftal" })
        let state = try dict(swiftalPin, "state")
        let version = try string(state, "version")
        #expect(minVersion == version, "tokens.json engine.minVersion (\(minVersion)) != Package.resolved (\(version))")
    }

    // MARK: - Cydeck Palette

    @Test func cydeckPaletteMatchesThemeInkAndCriticalRim() throws {
        let tokens = try loadTokens()
        let palette = try dict(tokens, "palette")
        let themes = try dict(tokens, "themes")
        let cydeckTheme = try dict(themes, "cydeck")
        #expect(try string(cydeckTheme, "appearanceKey") == PanelAppearance.cydeck.rawValue)
        let cydeck = try dict(cydeckTheme, "palette")

        let inkCases: [(String, Theme.Ink)] = [
            ("ground", .ground), ("surface", .surface), ("cyan", .cyan), ("amber", .amber),
            ("green", .green), ("magenta", .magenta), ("text", .text), ("muted", .muted),
            ("track", .track), ("yellow", .yellow), ("danger", .danger), ("blue", .blue),
            ("fury", .fury), ("voidRed", .voidRed),
        ]
        #expect(inkCases.count == Theme.Ink.allCases.count)
        #expect(Set(palette.keys) == Set(cydeck.keys))

        for (name, ink) in inkCases {
            expectHex(ink.rawValue, matches: try string(palette, name), "palette.\(name)")
            expectHex(ink.rawValue, matches: try string(cydeck, name), "themes.cydeck.palette.\(name)")
        }

        expectHex(Theme.Ink.focus.rawValue, matches: try string(palette, "focus"), "palette.focus")
        expectHex(Theme.Ink.focus.rawValue, matches: try string(cydeck, "focus"), "themes.cydeck.palette.focus")
        try expectColor(SwiftalBezelFrame.criticalRim, hex: try string(palette, "criticalRim"), "palette.criticalRim")
        try expectColor(SwiftalBezelFrame.criticalRim, hex: try string(cydeck, "criticalRim"), "themes.cydeck.palette.criticalRim")
    }

    // MARK: - Typography

    @Test func typographyFacesAndRolesMatchTheme() throws {
        let tokens = try loadTokens()
        let typo = try dict(tokens, "typography")
        let faces = try dict(typo, "faces")
        let roles = try dict(typo, "roles")

        let expectedFaces: [(String, PanelFonts.Face)] = [
            ("orbitronBlack", .orbitronBlack),
            ("orbitronBold", .orbitronBold),
            ("monoRegular", .monoRegular),
            ("monoBold", .monoBold),
        ]
        #expect(expectedFaces.count == PanelFonts.Face.allCases.count)
        #expect(Set(faces.keys) == Set(expectedFaces.map(\.0)))
        for (key, face) in expectedFaces {
            #expect(try string(faces, key) == "\(face.rawValue).ttf")
        }

        let expectedRoles: [(String, Theme.TypeRole, String, PanelFonts.Face?)] = [
            ("wordmark", .wordmark, "orbitronBlack", .orbitronBlack),
            ("instrument", .instrument, "orbitronBold", .orbitronBold),
            ("cpu", .cpu, "monoBold", .monoBold),
            ("percent", .percent, "monoBold", .monoBold),
            ("reading", .reading, "monoBold", .monoBold),
            ("data", .data, "monoRegular", .monoRegular),
            ("heading", .heading, "systemSemibold", nil),
            ("body", .body, "systemRegular", nil),
            ("dialog", .dialog, "systemBold", nil),
        ]
        #expect(Set(roles.keys) == Set(expectedRoles.map(\.0)))
        for (key, role, faceName, expectedFace) in expectedRoles {
            let entry = try dict(roles, key)
            #expect(try string(entry, "face") == faceName, "role.\(key).face")
            #expect(role.face == expectedFace, "role.\(key).face enum mismatch")
            expectFloat(try double(entry, "sizePt"), matches: Double(role.size), "role.\(key).sizePt")
            expectFloat(try double(entry, "trackingPt"), matches: Double(role.tracking), "role.\(key).trackingPt")
        }
    }

    // MARK: - Geometry

    @Test func geometryMatchesThemeSize() throws {
        let tokens = try loadTokens()
        let geo = try dict(tokens, "geometry")
        let pairs: [(String, CGFloat)] = [
            ("panelWidthPt", Theme.Size.panelWidth),
            ("panelHeightPt", Theme.Size.panelHeight),
            ("dialogWidthPt", Theme.Size.dialogWidth),
            ("dialogHeightPt", Theme.Size.dialogHeight),
            ("headerHeightPt", Theme.Size.headerHeight),
            ("railHeightPt", Theme.Size.railHeight),
            ("displayMarginPt", Theme.Size.displayMargin),
            ("panelInsetPt", Theme.Size.panelInset),
            ("sectionGapPt", Theme.Size.sectionGap),
            ("cardInsetPt", Theme.Size.cardInset),
            ("rowGapPt", Theme.Size.rowGap),
            ("cardChamferPt", Theme.Size.cardChamfer),
            ("smallChamferPt", Theme.Size.smallChamfer),
            ("dialogChamferPt", Theme.Size.dialogChamfer),
            ("bracketArmPt", Theme.Size.bracketArm),
            ("bracketStrokePt", Theme.Size.bracketStroke),
            ("baseStrokePt", Theme.Size.baseStroke),
            ("focusStrokePt", Theme.Size.focusStroke),
            ("contrastStrokePt", Theme.Size.contrastStroke),
            ("buttonWidthPt", Theme.Size.buttonWidth),
            ("buttonHeightPt", Theme.Size.buttonHeight),
            ("plotHeightPt", Theme.Size.plotHeight),
            ("gridTilePt", Theme.Size.gridTile),
            ("scanlineStepPt", Theme.Size.scanlineStep),
        ]
        for (key, value) in pairs {
            expectFloat(try double(geo, key), matches: Double(value), "geometry.\(key)")
        }
    }

    // MARK: - Deus Ex Foundry & HistorySheet Aliases

    @Test func deusExFoundryAndSheetAliasesMatchSource() throws {
        let tokens = try loadTokens()
        let deus = try dict(dict(tokens, "themes"), "deusExMachina")
        #expect(try string(deus, "appearanceKey") == PanelAppearance.dem.rawValue)
        let foundry = try dict(deus, "foundry")
        let archive = try dict(deus, "archive")
        let machinery = try dict(deus, "machinery")
        let energy = try dict(deus, "energy")
        let aliases = try dict(deus, "sheetAliases")

        let foundryPairs: [(String, ColorRGBA)] = [
            ("sootCharcoal", HistoryFoundry.sootCharcoal),
            ("castIron", HistoryFoundry.castIron),
            ("walnut", HistoryFoundry.walnut),
            ("rivetShadow", HistoryFoundry.rivetShadow),
        ]
        let archivePairs: [(String, ColorRGBA)] = [
            ("parchment", HistoryFoundry.parchment),
            ("ivory", HistoryFoundry.ivory),
            ("agedInk", HistoryFoundry.agedInk),
        ]
        let machineryPairs: [(String, ColorRGBA)] = [
            ("brass", HistoryFoundry.brass),
            ("brassBright", HistoryFoundry.brassBright),
            ("brassDark", HistoryFoundry.brassDark),
            ("copper", HistoryFoundry.copper),
            ("copperDark", HistoryFoundry.copperDark),
            ("verdigris", HistoryFoundry.verdigris),
            ("verdigrisMid", HistoryFoundry.verdigrisMid),
            ("verdigrisBright", HistoryFoundry.verdigrisBright),
        ]
        let energyPairs: [(String, ColorRGBA)] = [
            ("amber", HistoryFoundry.amber),
            ("amberWarm", HistoryFoundry.amberWarm),
            ("rustRed", HistoryFoundry.rustRed),
            ("rustBright", HistoryFoundry.rustBright),
            ("steamBlue", HistoryFoundry.steamBlue),
            ("steamBright", HistoryFoundry.steamBright),
        ]

        #expect(foundry.count == 4 && archive.count == 3 && machinery.count == 8 && energy.count == 6)
        for (k, c) in foundryPairs { try expectColor(c, hex: try string(foundry, k), "foundry.\(k)") }
        for (k, c) in archivePairs { try expectColor(c, hex: try string(archive, k), "archive.\(k)") }
        for (k, c) in machineryPairs { try expectColor(c, hex: try string(machinery, k), "machinery.\(k)") }
        for (k, c) in energyPairs { try expectColor(c, hex: try string(energy, k), "energy.\(k)") }

        func resolve(_ ref: String) throws -> String {
            let parts = ref.split(separator: ".").map(String.init)
            #expect(parts.count == 2)
            let group = try dict(deus, parts[0])
            return try string(group, parts[1])
        }

        let sheetPairs: [(String, ColorRGBA)] = [
            ("paper", HistorySheet.paper),
            ("ink", HistorySheet.ink),
            ("detail", HistorySheet.detail),
            ("rule", HistorySheet.rule),
            ("teal", HistorySheet.teal),
            ("cursor", HistorySheet.cursor),
        ]
        #expect(aliases.count == sheetPairs.count)
        for (key, color) in sheetPairs {
            try expectColor(color, hex: try resolve(try string(aliases, key)), "sheetAliases.\(key)")
        }
    }

    // MARK: - Low Power Palettes

    @Test func lowPowerPalettesMatchDefaultOptions() throws {
        let tokens = try loadTokens()
        let lowPower = try dict(dict(tokens, "themes"), "lowPower")

        let cases: [(String, LowPowerPalette)] = [
            ("cydeck", LowPowerPalette(.cydeck)),
            ("deusExMachina", LowPowerPalette(.dem)),
        ]
        for (key, p) in cases {
            let entry = try dict(lowPower, key)
            if let frameFill = p.frameFill {
                try expectColor(frameFill, hex: try string(entry, "frameFill"), "\(key).frameFill")
            } else {
                #expect(entry["frameFill"] is NSNull, "\(key).frameFill must be null")
            }
            try expectColor(p.plateFill, hex: try string(entry, "plateFill"), "\(key).plateFill")
            try expectColor(p.plateInsetFill, hex: try string(entry, "plateInsetFill"), "\(key).plateInsetFill")
            try expectColor(p.border, hex: try string(entry, "border"), "\(key).border")
            try expectColor(p.activeBorder, hex: try string(entry, "activeBorder"), "\(key).activeBorder")
            try expectColor(p.accent, hex: try string(entry, "accent"), "\(key).accent")
            try expectColor(p.secondaryAccent, hex: try string(entry, "secondaryAccent"), "\(key).secondaryAccent")
            try expectColor(p.text, hex: try string(entry, "text"), "\(key).text")
            try expectColor(p.muted, hex: try string(entry, "muted"), "\(key).muted")
            try expectColor(p.ok, hex: try string(entry, "ok"), "\(key).ok")
            try expectColor(p.warning, hex: try string(entry, "warning"), "\(key).warning")
            try expectColor(p.critical, hex: try string(entry, "critical"), "\(key).critical")
            try expectColor(p.buttonFill, hex: try string(entry, "buttonFill"), "\(key).buttonFill")
            try expectColor(p.selectedFill, hex: try string(entry, "selectedFill"), "\(key).selectedFill")
            try expectColor(p.selectedText, hex: try string(entry, "selectedText"), "\(key).selectedText")
            expectFloat(try double(entry, "cut"), matches: Double(p.cut), "\(key).cut")
        }
    }

    // MARK: - Spatial & Depth Constants

    @Test func spatialAndHistoryDepthConstantsMatchSource() throws {
        let tokens = try loadTokens()
        let spatial = try dict(tokens, "spatial")

        expectFloat(try double(spatial, "fovDegrees"), matches: Double(PanelSpatial.fovDegrees), "spatial.fovDegrees")
        expectFloat(try double(spatial, "maxParallaxPt"), matches: Double(PanelSpatial.maxParallax), "spatial.maxParallaxPt")
        expectFloat(try double(spatial, "eyeDistanceAt690Pt"),
                    matches: Double(PanelSpatial.distance(panelHeight: Float(Theme.Size.panelHeight))),
                    "spatial.eyeDistanceAt690Pt", tolerance: 1e-3)
        expectFloat(try double(spatial, "gridZ"), matches: Double(PanelSpatial.gridZ), "spatial.gridZ")
        expectFloat(try double(spatial, "gridBrightness"), matches: Double(PanelSpatial.gridBrightness), "spatial.gridBrightness")
        expectFloat(try double(spatial, "processZ"), matches: Double(PanelSpatial.processZ), "spatial.processZ")
        expectFloat(try double(spatial, "processBrightness"), matches: Double(PanelSpatial.processBrightness), "spatial.processBrightness")

        let coreZ = try dict(spatial, "coreZ")
        expectFloat(try double(coreZ, "internal"), matches: Double(PanelSpatial.coreZ.internal), "coreZ.internal")
        expectFloat(try double(coreZ, "implants"), matches: Double(PanelSpatial.coreZ.implants), "coreZ.implants")

        let coreBrightness = try dict(spatial, "coreBrightness")
        expectFloat(try double(coreBrightness, "internal"), matches: Double(PanelSpatial.coreBrightness.internal), "coreBrightness.internal")
        expectFloat(try double(coreBrightness, "implants"), matches: Double(PanelSpatial.coreBrightness.implants), "coreBrightness.implants")

        let coreScale = try dict(spatial, "coreScale")
        expectFloat(try double(coreScale, "internal"), matches: Double(PanelSpatial.coreScale.internal), "coreScale.internal")
        expectFloat(try double(coreScale, "implants"), matches: Double(PanelSpatial.coreScale.implants), "coreScale.implants")

        let depth = try dict(spatial, "historyDepthZ")
        let depthPairs: [(String, Float, Float)] = [
            ("abyss", HistoryDepthZ.abyss, HistoryDepthLayerID.abyssZ),
            ("roseWheel", HistoryDepthZ.roseWheel, HistoryDepthLayerID.roseWheelZ),
            ("vault", HistoryDepthZ.vault, HistoryDepthLayerID.vaultZ),
            ("flywheel", HistoryDepthZ.flywheel, HistoryDepthLayerID.flywheelZ),
            ("gallery", HistoryDepthZ.gallery, HistoryDepthLayerID.galleryZ),
            ("alcoves", HistoryDepthZ.alcoves, HistoryDepthLayerID.alcovesZ),
            ("shutter", HistoryDepthZ.shutter, HistoryDepthLayerID.shutterZ),
        ]
        #expect(depth.count == depthPairs.count)
        for (key, z, layerZ) in depthPairs {
            #expect(z == layerZ, "HistoryDepthZ.\(key) (\(z)) != HistoryDepthLayerID.\(key)Z (\(layerZ))")
            expectFloat(try double(depth, key), matches: Double(z), "historyDepthZ.\(key)")
        }

        let iris = try dict(spatial, "historyIrisZ")
        expectFloat(try double(iris, "trunnion"), matches: Double(HistoryIrisZ.trunnion), "historyIrisZ.trunnion")
        expectFloat(try double(iris, "nearMargin"), matches: Double(HistoryIrisZ.nearMargin), "historyIrisZ.nearMargin")
        expectFloat(try double(iris, "depthSpan"), matches: Double(HistoryIrisZ.depthSpan), "historyIrisZ.depthSpan")
    }

    // MARK: - Motion & Transitions

    @Test func motionAndDeusExTimingsMatchSource() throws {
        let tokens = try loadTokens()
        let motion = try dict(tokens, "motion")
        let transitions = try dict(motion, "transitions")
        let deus = try dict(motion, "deusExMachina")
        let shutter = try dict(deus, "historyIrisShutter")
        let vfx = try dict(motion, "cyberpsychosisVFX")

        expectFloat(try double(motion, "morphExpandSeconds"), matches: Theme.Motion.deckExpand, "morphExpandSeconds")
        expectFloat(try double(motion, "morphCollapseSeconds"), matches: Theme.Motion.deckCollapse, "morphCollapseSeconds")
        expectFloat(try double(motion, "parallaxReturnSeconds"), matches: Theme.Motion.parallaxReturn, "parallaxReturnSeconds")
        expectFloat(try double(motion, "impactDurationSeconds"), matches: CRTMath.impactDuration, "impactDurationSeconds")
        expectFloat(try double(motion, "glitchDurationSeconds"),
                    matches: Double(CRTMath.transition(.glitch).timeline.duration),
                    "glitchDurationSeconds")
        expectFloat(try double(motion, "bootSeconds"), matches: Theme.Motion.boot, "bootSeconds")
        expectFloat(try double(motion, "bracketSeconds"), matches: Theme.Motion.bracket, "bracketSeconds")
        expectFloat(try double(motion, "chartPeriodSeconds"), matches: Theme.Motion.chart, "chartPeriodSeconds")
        expectFloat(try double(motion, "gridPeriodSeconds"), matches: Theme.Motion.grid, "gridPeriodSeconds")
        expectFloat(try double(motion, "hazardPeriodSeconds"), matches: Theme.Motion.hazard, "hazardPeriodSeconds")
        expectFloat(try double(motion, "sparkPeriodSeconds"), matches: Theme.Motion.spark, "sparkPeriodSeconds")
        expectFloat(try double(motion, "shimmerPeriodSeconds"), matches: Theme.Motion.shimmer, "shimmerPeriodSeconds")

        let transitionPairs: [(String, Double)] = [
            ("implantBlendSeconds", Theme.Motion.implantBlend),
            ("selectionPulseSeconds", Theme.Motion.selectionPulse),
            ("inspectorSeconds", Theme.Motion.inspector),
            ("telemetrySeconds", Theme.Motion.telemetry),
            ("processTabSeconds", Theme.Motion.processTab),
            ("traceRevealSeconds", Theme.Motion.traceReveal),
            ("orphanRevealSeconds", Theme.Motion.orphanReveal),
            ("settingsRevealSeconds", Theme.Motion.settingsReveal),
            ("stratumSeconds", Theme.Motion.stratum),
            ("zReturnSeconds", Theme.Motion.zReturn),
            ("starFlashSeconds", Theme.Motion.starFlash),
            ("hudFrameSeconds", Theme.Motion.hudFrame),
            ("tierScrambleSeconds", Theme.Motion.tierScramble),
        ]
        for (key, value) in transitionPairs {
            expectFloat(try double(transitions, key), matches: value, "transitions.\(key)")
        }

        expectFloat(try double(deus, "historyTransformExpandSeconds"),
                    matches: HistoryTransformerVariant.active.expandDuration, "historyTransformExpandSeconds")
        expectFloat(try double(deus, "historyTransformCollapseSeconds"),
                    matches: HistoryTransformerVariant.active.collapseDuration, "historyTransformCollapseSeconds")

        #expect(Int(try double(shutter, "bladeCount")) == HistoryIrisShutter.bladeCount)
        expectFloat(try double(shutter, "closingSeconds"), matches: Double(HistoryIrisShutter.closingDuration), "shutter.closingSeconds")
        expectFloat(try double(shutter, "lockSeconds"), matches: Double(HistoryIrisShutter.lockDuration), "shutter.lockSeconds")
        expectFloat(try double(shutter, "openingSeconds"), matches: Double(HistoryIrisShutter.openingDuration), "shutter.openingSeconds")
        expectFloat(try double(shutter, "lockEndSeconds"),
                    matches: Double(HistoryIrisShutter.closingDuration + HistoryIrisShutter.lockDuration),
                    "shutter.lockEndSeconds")
        expectFloat(try double(shutter, "totalSeconds"),
                    matches: Double(HistoryIrisShutter.closingDuration + HistoryIrisShutter.lockDuration + HistoryIrisShutter.openingDuration),
                    "shutter.totalSeconds")
        expectFloat(try double(shutter, "staggerShareClosing"),
                    matches: Double(HistoryIrisShutter.staggerShare.closing), "shutter.staggerShareClosing", tolerance: 1e-5)
        expectFloat(try double(shutter, "staggerShareOpening"),
                    matches: Double(HistoryIrisShutter.staggerShare.opening), "shutter.staggerShareOpening", tolerance: 1e-5)

        expectFloat(try double(vfx, "impactCooldownSeconds"), matches: Theme.Motion.impactCooldown, "vfx.impactCooldownSeconds")
        expectFloat(try double(vfx, "empShockwaveSeconds"), matches: Theme.Motion.empShockwave, "vfx.empShockwaveSeconds")
        expectFloat(try double(vfx, "thermalBreathSeconds"), matches: Theme.Motion.thermalBreath, "vfx.thermalBreathSeconds")
        expectFloat(try double(vfx, "sandevistanMax"), matches: Double(CRTScreenEffect.sandevistanPeak), "vfx.sandevistanMax")
    }

    @Test func panelAppearanceMigratesLegacyHisIdentifier() throws {
        #expect(PanelAppearance.dem.rawValue == "dem")

        let suite = "cydeck.tests.dem-migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("his", forKey: "panelAppearance")
        #expect(PanelAppearance.stored(in: defaults) == .dem)
        #expect(defaults.string(forKey: "panelAppearance") == "dem")

        let decodedLegacy = try JSONDecoder().decode(PanelAppearance.self, from: Data("\"his\"".utf8))
        #expect(decodedLegacy == .dem)
        let decodedDem = try JSONDecoder().decode(PanelAppearance.self, from: Data("\"dem\"".utf8))
        #expect(decodedDem == .dem)
        let encodedDem = String(data: try JSONEncoder().encode(PanelAppearance.dem), encoding: .utf8)
        #expect(encodedDem == "\"dem\"")
    }
}
