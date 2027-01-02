import G2Core
import G2EditorCore

/// Polecenia menu pod prawym przyciskiem, których kanwa nie umie wykonać sama.
///
/// Kanwa jest `struct`em bez dostępu do `PatchState` — całą resztę interakcji ma
/// w osobnych domknięciach. Tych jest jednak kilkanaście i wszystkie służą jednej
/// rzeczy (menu kontekstowe parametru, kabla i modułu), więc jadą razem w jednej
/// paczce zamiast puchnąć listę parametrów widoku.
///
/// Zakres odpowiada trzem menu z instrukcji Clavii: „Parameter popup" i „Cable popup"
/// (str. 70–71) oraz brakującym pozycjom „Module popup" (str. 69).
///
/// ⚠️ What the menu only shows (counts, assignments) the canvas reads from its own `patch`, not through here: the menu
/// is built with every redraw, and a question to `PatchState` ties the canvas to every change of every slot
/// (measured 2026-12-31) → [[Docs/ui/canvas-performance]].
struct PatchCanvasCommands {
    // MARK: - Parametr → gałka panelu

    /// „Assign ▸ Page X" — parametr na pierwszą wolną gałkę wskazanej strony.
    var assignKnobToPage: ((_ moduleID: Int, _ paramIndex: Int, _ page: Int) -> Void)?
    /// „Assign ▸ Disable".
    var clearKnob: ((_ moduleID: Int, _ paramIndex: Int) -> Void)?

    /// „Global Assign ▸ Page X" — to samo na wspólnych stronach performance'u.
    var assignGlobalKnobToPage: ((_ moduleID: Int, _ paramIndex: Int, _ page: Int) -> Void)?
    var clearGlobalKnob: ((_ moduleID: Int, _ paramIndex: Int) -> Void)?
    var globalKnobIndexFor: ((_ moduleID: Int, _ paramIndex: Int) -> Int?)?
    var globalKnobPagesUsed: (() -> [Bool])?

    /// „Assign ▸ Page X ▸ Multi Column" z menu modułu — wszystkie jego parametry naraz.
    var assignAllModuleParameters: ((_ moduleID: Int, _ page: Int, _ global: Bool) -> Void)?

    /// "Edit Name…" of a button; `position` counts the buttons of a switch.
    var renameButton: ((_ moduleID: Int, _ paramIndex: Int, _ position: Int, _ name: String) -> Void)?

    // MARK: - Parametr → MIDI CC

    var assignMidiController: ((_ moduleID: Int, _ paramIndex: Int, _ cc: Int) -> Void)?
    var clearMidiController: ((_ moduleID: Int, _ paramIndex: Int) -> Void)?

    /// „Assign MIDI to Selection" / „Deassign MIDI from Selection" (instrukcja, str. 130)
    /// — wszystkie parametry zaznaczonych modułów naraz.
    var assignMidiToModules: ((_ moduleIDs: Set<Int>) -> Void)?
    var clearMidiFromModules: ((_ moduleIDs: Set<Int>) -> Void)?

    // MARK: - Kable

    /// „Disconnect" — odpina gniazdo i zszywa łańcuch.
    var disconnectCable: ((G2Cable) -> Void)?
    /// Delete na kablach zaznaczonych ⇧-klikiem — każdy jak „Disconnect", jeden krok undo.
    var disconnectCables: (([G2Cable]) -> Void)?
    /// „Break" — przerywa łańcuch bez zszywania.
    var breakCable: ((G2Cable) -> Void)?
    /// „Delete" — cały łańcuch szeregowy.
    var deleteCableChain: ((G2Cable) -> Void)?
    /// „Color ▸" — kolor całego łańcucha.
    var setCableColor: ((G2Cable, CableColor) -> Void)?
    /// „Delete Unused Cables".
    var deleteUnusedCables: (() -> Void)?
    /// „Disconnect Cables ▸" z menu modułu — kable zaznaczonych modułów.
    var disconnectModuleCables: ((_ moduleIDs: Set<Int>, CableDisconnectScope) -> Void)?
    /// „Disconnect All Cables" z menu tła — cały patch.
    var disconnectAllCables: (() -> Void)?

    // MARK: - Moduły

    /// „Paste Params" — same wartości ze schowka na wskazane moduły.
    var pasteParams: ((_ moduleIDs: Set<Int>) -> Void)?
    /// „Same Value in Selected Modules" — the control's value goes to the others of its type.
    var copyValueToSelected: ((_ moduleID: Int, _ index: Int, _ isMode: Bool) -> Void)?
    /// „Copy to Variation ▸" of a control or whole modules — the values heard now, once.
    var copyToVariations: ((_ parameters: [(moduleID: Int, paramIndex: Int)], _ variations: Set<Int>) -> Void)?
    /// Sekcja 0x5B obszaru — kopiowanie (⌘C z menu modułu) zabiera podpisy modułów.
    var moduleLabels: (() -> G2ModuleLabelSection?)?
    /// „Save Selection as Block…" — wskazane moduły jako nowy plik w folderze bloków.
    var saveModulesAsBlock: ((_ moduleIDs: Set<Int>) -> Void)?
    /// Wskazane moduły jako blok — wyciągnięte z kanwy na listę Patches ▸ Blocks.
    var blockFromModules: ((_ moduleIDs: Set<Int>) -> G2Patch?)?
    /// „Delete Unused Modules" z menu tła.
    var deleteUnusedModules: (() -> Void)?
    /// „Sequence Editor…" on a step-sequencer module — shows it in the editor window.
    var openSequenceEditor: ((_ moduleID: Int) -> Void)?
    /// A module became the clicked one — the open Sequence Editor follows sequencers.
    var moduleClicked: ((_ moduleID: Int) -> Void)?
    /// A module or its control got the focus in the editor — the G2 follows.
    var parameterFocused: ((_ moduleID: Int, _ paramIndex: Int) -> Void)?
}
