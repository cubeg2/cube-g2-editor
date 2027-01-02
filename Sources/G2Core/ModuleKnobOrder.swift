// ModuleKnobOrder.swift
// Which parameters of a module go to knobs when the whole module is assigned, and in which order.
//
// As in the original editor: the most important parameters come first (a filter starts with Freq,
// an envelope with Attack), and a button that already sits under a knob (Mute under a mixer level,
// KBT under Freq) gets no knob of its own. That way a whole FltNord fits on one page.
// The pairs themselves → `ModuleParameterLinks`.

import Foundation

public enum ModuleKnobOrder {
    /// Parameter indexes in knob order, without the buttons that come along with their knobs.
    public static func parameters(ofModuleType typeID: Int, count: Int) -> [Int] {
        if let order = orders[typeID] { return order.filter { $0 < count } }
        let buttons = ModuleParameterLinks.buttonsUnderKnobs(moduleTypeID: typeID)
        return (0 ..< count).filter { !buttons.contains($0) }
    }

    /// Modules whose order is simply that of their parameters are not listed.
    private static let orders: [Int: [Int]] = [
        3: [0, 2, 1], // 4-Out
        4: [0, 2, 1], // 2-Out
        7: [0, 1, 3, 8, 6, 7, 5, 9], // OscB
        8: [0, 1, 3, 5, 6, 7, 8], // OscShpB
        9: [0, 1, 7, 4, 5], // OscC
        12: [0, 1, 2], // Reverb
        13: [0, 1, 3, 5, 6, 7], // OscString
        18: [1, 0], // X-Fade
        20: [1, 2, 3, 4, 6, 0], // EnvADSR
        23: [0, 4, 1, 5, 2, 6, 3, 7, 8, 9], // ModADSR
        24: [0, 1, 2, 4], // LfoC
        25: [0, 3, 11, 2, 9, 5, 8, 7, 6, 10, 4], // LfoShpA
        26: [0, 3, 4, 2, 1, 6, 5], // LfoA
        27: [0, 1, 4], // OscMaster
        28: [0, 1, 3, 2], // Saturate
        29: [1, 0, 2, 3, 4], // MetNoise
        32: [0, 1, 2, 3], // Eq2Band
        33: [0, 1, 2, 3, 4, 5], // Eq3Band
        34: [0, 1, 3, 2], // ShpExp
        38: [0, 1], // Pulse
        42: [0, 1], // Delay
        43: [0], // Constant
        45: [6, 7, 0, 1, 2, 8, 4, 5, 3, 9], // FltVoice
        46: [1, 2, 4, 6, 0], // EnvAHD
        47: [1, 0], // Pan
        48: [0, 6, 1, 7, 2, 8, 3, 9, 4, 10, 5, 11, 12], // MixStereo
        49: [0, 1, 4, 5, 6], // FltMulti
        50: [0, 2], // ConstSwT
        51: [0, 1, 7, 8, 4, 9, 5, 6], // FltNord
        52: [4, 0, 5, 1, 6, 2, 7, 3, 9, 11, 12], // EnvMulti
        58: [0, 2, 4, 1, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], // DrumSynth
        61: [1, 0, 2, 3], // Clip
        62: [1, 0, 3, 4, 2], // Overdrive
        66: [1, 0, 3, 2, 4], // Mix2-1B
        68: [0, 3, 1, 2, 4], // ClkGen
        74: [1, 0, 2], // WaveWrap
        84: [1, 3, 6, 0], // EnvADR
        87: [0, 1, 3], // FltLP
        92: [0, 1, 3, 4, 5], // FltClassic
        94: [0, 1], // StChorus
        96: [0, 1, 4], // OscD
        97: [0, 1, 3, 4, 5], // OscA
        102: [1, 0, 5, 2, 3, 8, 4, 6, 7, 9], // FltPhase
        103: [0, 1, 2, 4, 3], // EqPeak
        106: [0, 1, 3, 6, 5, 7], // OscNoise
        112: [0], // LevAdd
        117: [1, 0], // LevMod
        119: [2, 3, 4, 5, 6, 7, 8, 0, 1], // EnvADDSR
        121: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 34, 32, 33, 36, 35], // SeqNote
        123: [0, 1, 2, 3, 8, 9], // Mix4-1C
        125: [1, 0, 2], // WahWah
        127: [0, 2, 1], // Fx-In
        134: [0, 1, 3], // FltHP
        140: [0, 1, 2, 3, 8], // Mix4-1S
        144: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 34, 32, 33], // SeqEvent
        145: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 35, 32, 33, 37, 36, 34], // SeqVal
        146: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 35, 32, 33, 37, 36, 34], // SeqLev
        152: [0, 10, 11, 12, 13, 2, 3, 4, 5, 6, 7, 8, 9, 1], // KeyQuant
        154: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 32, 34, 36, 35, 33], // SeqCtr
        157: [1, 0], // LevConv
        158: [0, 2], // Glide
        161: [0, 1, 2, 3, 4, 5, 6, 7, 16, 17], // MixFader
        162: [0, 1, 3, 4, 5, 6, 7], // FltComb
        163: [0, 1, 3, 9, 7, 8, 5, 10], // OscShpA
        164: [0, 1, 3, 5, 11, 6, 7, 8, 12, 9, 10], // OscDual
        169: [0, 3, 1, 4, 2, 5, 6, 7], // ModAHD
        170: [0, 2, 1], // 2-In
        176: [0, 1, 2, 3, 5], // DelayA
        177: [0, 1, 2, 8, 3, 4, 5, 6], // DelayB
        180: [0, 1, 3, 4, 5, 6, 24, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 19, 21, 22], // Operator
        182: [0, 1, 2, 3, 4, 5, 6, 7, 10, 8], // DlyStereo
        183: [0, 1, 6, 4, 5], // OscPM
        184: [0, 2], // Mix1-1A
        185: [0, 2], // Mix1-1S
        188: [0, 2], // ConstSwM
        189: [1, 2, 0, 3], // NoiseGate
        190: [0, 1, 4, 3, 5, 6, 9, 8, 7], // LfoB
        194: [0, 2, 4], // Mix2-1A
        195: [0, 2, 3], // ModAmt
        196: [0, 1, 4, 5, 6, 7, 8], // OscPerc
        200: [0, 1, 5, 2, 4, 6], // RandomA
        202: [0, 3, 4, 2, 1, 6, 5, 8], // RandomB
        208: [0, 1, 3, 2, 4, 5, 6], // RndPattern
    ]
}
