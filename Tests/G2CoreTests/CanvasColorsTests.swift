@testable import G2EditorCore
import XCTest

/// Własne kolory ciemnych wyglądów i wygląd kabli (Settings ▸ Display).
final class CanvasColorsTests: XCTestCase {
    func testPaintSurvivesItsText() {
        let paint = CanvasPaint(red: 0x40, green: 0x8F, blue: 0xFF, opacity: 30)
        XCTAssertEqual(paint.text, "#408FFF 30%")
        XCTAssertEqual(CanvasPaint(paint.text), paint)
        XCTAssertEqual(CanvasPaint("#0b0d0f"), CanvasPaint(red: 11, green: 13, blue: 15))
        for broken in ["", "408FFF", "#408FF", "#40 8FFF", "#408FFF 30", "#408FFF 30% x", "#GGGGGG"] {
            XCTAssertNil(CanvasPaint(broken), broken)
        }
    }

    /// Nietknięty wygląd zapisuje się jako pusty tekst, więc idzie za kolorami programu.
    func testOnlyChangesAreStored() {
        var colors = CanvasColors.standard(for: .darkColor)
        XCTAssertEqual(colors.changes(for: .darkColor), "")
        colors[.knobs].opacity = 50
        colors.moduleColor = 40
        let stored = colors.changes(for: .darkColor)
        XCTAssertTrue(stored.contains("knobs"))
        XCTAssertFalse(stored.contains("canvas"))
        XCTAssertEqual(CanvasColors(text: stored, for: .darkColor), colors)
    }

    func testBrokenTextGivesTheStandardColors() {
        for text in ["", "abc", "{}", ##"{"knobs":"blue","moduleColor":"much","glitter":"#FFFFFF"}"##] {
            XCTAssertEqual(CanvasColors(text: text, for: .totalDark), .standard(for: .totalDark), text)
        }
    }

    func testCopiedColorsPasteIntoTheOtherLook() {
        var colors = CanvasColors.standard(for: .totalDark)
        colors[.values] = CanvasPaint(red: 255, green: 120, blue: 0)
        XCTAssertEqual(CanvasColors.pasted(colors.fullText, for: .darkColor), colors)
        XCTAssertNil(CanvasColors.pasted("hello", for: .darkColor))
        XCTAssertNil(CanvasColors.pasted(##"{"name":"#FFFFFF"}"##, for: .darkColor))
    }

    func testValuesStayInRange() {
        var colors = CanvasColors.standard(for: .darkColor)
        colors.moduleColor = 180
        XCTAssertEqual(colors.moduleColor, 100)
        XCTAssertEqual(CanvasColors(text: #"{"moduleColor":"-5"}"#, for: .darkColor).moduleColor, 0)
        XCTAssertEqual(CanvasPaint(red: 0, green: 0, blue: 0, opacity: 300).opacity, 100)
    }

    /// Każdy rodzaj elementów ma swój wiersz w ustawieniach, dokładnie jeden.
    func testEveryItemHasOneRow() {
        let rows = CanvasColorItem.modules + CanvasColorItem.controls + CanvasColorItem.greens
        XCTAssertEqual(rows.count, CanvasColorItem.allCases.count)
        XCTAssertEqual(Set(rows), Set(CanvasColorItem.allCases))
    }

    func testCablesAreFullUnlessTransparent() {
        XCTAssertEqual(CableTone().opacity, 1)
        XCTAssertEqual(CableTone().saturation, 1)
        XCTAssertEqual(CableTone(saturation: 60, opacity: 40).opacity, 1)
        let transparent = CableTone(saturation: 60, opacity: 40, transparent: true)
        XCTAssertEqual(transparent.opacity, 0.4)
        XCTAssertEqual(transparent.saturation, 0.6)
        XCTAssertEqual(CableTone(opacity: 0, transparent: true).opacity, 0.05)
    }

    func testCableWidthStaysInRange() {
        XCTAssertEqual(CableTone().width, 1)
        XCTAssertEqual(CableTone(width: 150).width, 1.5)
        XCTAssertEqual(CableTone(width: 10).width, 0.5)
        XCTAssertEqual(CableTone(width: 900).width, 2)
    }

    /// Rysunek bez ustawień (zdjęcia modułów) ma pełne kolory, program startuje ze spokojniejszymi.
    func testCableSettingsStartCalmerThanTheDrawing() {
        XCTAssertEqual(CableTone.defaultSaturation, 65)
        XCTAssertEqual(CableTone.defaultOpacity, 52)
        XCTAssertEqual(CableTone().saturation, 1)
    }

    func testSocketColorIsStoredWithTheColors() {
        var colors = CanvasColors.standard(for: .totalDark)
        colors.socketColor = 140
        XCTAssertEqual(colors.socketColor, 100)
        colors.socketColor = 45
        XCTAssertEqual(CanvasColors(text: colors.changes(for: .totalDark), for: .totalDark), colors)
        XCTAssertEqual(CanvasColors.pasted(colors.fullText, for: .darkColor)?.socketColor, 45)
    }

    // MARK: - Presety

    /// Nazwę presetu w menu poznajemy po samych kolorach, więc dwa nie mogą być takie same.
    func testReadyMadePresetsDiffer() {
        for look in [CanvasLook.totalDark, .darkColor] {
            let presets = CanvasColorPreset.readyMade(for: look)
            XCTAssertEqual(presets.first?.colors, .standard(for: look))
            XCTAssertEqual(Set(presets.map(\.name)).count, presets.count)
            XCTAssertEqual(Set(presets.map(\.colors)).count, presets.count)
            for preset in presets {
                XCTAssertEqual(CanvasColors(text: preset.colors.changes(for: look), for: look), preset.colors, preset.name)
            }
        }
    }

    /// Napisy każdej palety da się przeczytać na jej panelu (kontrast WCAG 4,5 : 1).
    func testReadyMadeTextsAreReadable() {
        func light(_ paint: CanvasPaint) -> Double {
            func linear(_ byte: UInt8) -> Double {
                let value = Double(byte) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(paint.red) + 0.7152 * linear(paint.green) + 0.0722 * linear(paint.blue)
        }
        for preset in CanvasColorPreset.readyMade(for: .darkColor) {
            let panel = light(preset.colors[.panels])
            for item in [CanvasColorItem.names, .labels, .buttonText, .values] {
                let contrast = (light(preset.colors[item]) + 0.05) / (panel + 0.05)
                XCTAssertGreaterThan(contrast, 4.5, "\(preset.name) \(item)")
            }
        }
    }

    private var stage: CanvasLookSettings {
        CanvasLookSettings(look: .darkColor, sockets: .outline, morphRange: .ring, glow: 0.35, screens3D: false,
                           cableStyle: .straightThin, cableSaturation: 80, cableOpacity: 30, cableWidth: 150,
                           cablesTransparent: true)
    }

    func testLookSettingsSurviveTheirText() {
        XCTAssertEqual(CanvasLookSettings(text: stage.text), stage)
        XCTAssertEqual(CanvasLookSettings(text: #"{"look":"totalDark","cableWidth":"900","glow":"-3","sockets":"star"}"#),
                       CanvasLookSettings(look: .totalDark, cableWidth: 200))
        for broken in ["", "abc", "{}", #"{"look":"classic"}"#, #"{"sockets":"outline"}"#] {
            XCTAssertNil(CanvasLookSettings(text: broken), broken)
        }
    }

    /// Cały wygląd pasuje tylko przy tych samych gniazdach i kablach, same kolory przy każdych.
    func testWholeLookPresetRemembersMoreThanColors() {
        var colors = CanvasColors.standard(for: .darkColor)
        colors[.selection] = CanvasPaint(red: 255, green: 180, blue: 0)
        var library = CanvasColorPresetLibrary()
        library.save(colors, stage, as: "Stage")
        library.save(colors, as: "Colors")
        library = CanvasColorPresetLibrary(text: library.text)
        XCTAssertEqual(library.presets.map(\.settings), [stage, nil])

        var other = stage
        other.cableWidth = 100
        XCTAssertEqual(library.presets.map { $0.matches(colors, stage) }, [true, true])
        XCTAssertEqual(library.presets.map { $0.matches(colors, other) }, [false, true])
        library.save(colors, as: "Stage")
        XCTAssertNil(library.presets[0].settings, "zapis samych kolorów pod tą samą nazwą")
    }

    /// Zapisy sprzed koloru zaznaczenia i całych wyglądów.
    func testOldPresetsAndColorsStillLoad() throws {
        let old = ##"[{"name":"Mine","colors":"{\"knobs\":\"#FF0000\"}"}]"##
        let preset = try XCTUnwrap(CanvasColorPresetLibrary(text: old).presets.first)
        XCTAssertNil(preset.settings)
        XCTAssertEqual(preset.colors[.knobs], CanvasPaint(red: 255, green: 0, blue: 0))
        XCTAssertEqual(preset.colors[.selection].text, "#FFFFFF")
        for look in [CanvasLook.totalDark, .darkColor] {
            for ready in CanvasColorPreset.readyMade(for: look) {
                XCTAssertEqual(ready.colors[.selection].text, "#FFFFFF", ready.name)
            }
        }
    }

    func testOwnPresetsSurviveSaving() {
        var colors = CanvasColors.standard(for: .darkColor)
        colors.moduleColor = 70
        var library = CanvasColorPresetLibrary()
        library.save(colors, as: "  Stage \"A\" ")
        library.save(.standard(for: .totalDark), as: "Studio")
        library.save(colors, as: " ")
        XCTAssertEqual(library.presets.map(\.name), ["Stage \"A\"", "Studio"])
        XCTAssertEqual(CanvasColorPresetLibrary(text: library.text), library)

        library.save(colors, as: "Studio")
        XCTAssertEqual(library.presets.map(\.colors), [colors, colors])
        library.delete("Stage \"A\"")
        XCTAssertEqual(library.presets.map(\.name), ["Studio"])
        XCTAssertEqual(CanvasColorPresetLibrary(text: "abc"), CanvasColorPresetLibrary())
    }
}
