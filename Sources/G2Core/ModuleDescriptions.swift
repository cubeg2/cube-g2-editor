// ModuleDescriptions.swift
// Krótkie opisy modułów do dymków w przeglądarce (ikonka „i"). Teksty własne, nie kopia
// instrukcji: co moduł robi i do czego się przydaje, najwyżej `maxWords` słów.

public enum ModuleDescriptions {
    /// Granica długości — dłuższy dymek zasłaniałby za dużo kanwy (pilnuje jej test).
    public static let maxWords = 45

    /// Opis modułu o tym numerze typu.
    public static func text(forTypeID id: Int) -> String? {
        byTypeID[id]
    }

    static let byTypeID: [Int: String] = inOut
        .merging(note) { $1 }
        .merging(osc) { $1 }
        .merging(lfoAndRandom) { $1 }
        .merging(env) { $1 }
        .merging(filter) { $1 }
        .merging(fxAndDelay) { $1 }
        .merging(shaper) { $1 }
        .merging(level) { $1 }
        .merging(mixer) { $1 }
        .merging(switches) { $1 }
        .merging(logic) { $1 }
        .merging(sequencer) { $1 }
        .merging(midi) { $1 }
        .merging(physicalModelling) { $1 }

    private static let inOut: [Int: String] = [
        4: "Sends a stereo signal out of the patch: to the audio outputs, the FX area or the audio buses. The usual last module in a patch.",
        3: "Sends four separate signals to the audio outputs, the FX area or the buses. Use it when each signal needs its own destination.",
        170: "Brings in a stereo signal from the audio inputs or the audio buses.",
        171: "Brings in four separate signals from the audio inputs or the audio buses.",
        127: "Entry point of the FX area: receives the sum of all voices sent from the voice area. The more notes you hold, the louder the signal.",
        1: "Pitch, gate, note number and velocity of the key played, separately for each voice. The usual way to play a patch from the keyboard.",
        199: "Keyboard signals of a classic mono synth: pitch, gate and velocity of the last, lowest or highest key, sent to all voices. Good for a separate bass or lead line inside a polyphonic patch.",
        30: "Physical controls of the synth as signals: mod wheel, aftertouch, control pedal, sustain pedal, pitch stick and more. Patch them to anything you want to play by hand.",
        197: "Reports what the patch is doing: a signal when it is loaded or the variation changes, and the number of each voice. Use it to start things by itself or to make every voice different.",
        156: "Watches one chosen note and sends a gate and its velocity when that note is played. Ideal for drum sounds, each on its own key.",
        126: "A text label for your patch. Rename it to describe a group of modules. It makes no sound and is not shown on the G2 itself.",
    ]

    private static let note: [Int: String] = [
        75: "Rounds a control signal to steps of a chosen number of semitones, after scaling it with Range. Turns an LFO or random signal into notes.",
        152: "Rounds a control signal to the notes you switch on in the small keyboard, after scaling it with Range. Keeps random or LFO melodies in your scale.",
        22: "Rounds a control signal to steps of the harmonic series. Patch it to the pitch of an oscillator to jump between exact overtones.",
        72: "Attenuator for note signals, with its range shown in semitones. Use it to set exactly how far a control signal moves the pitch.",
        158: "Smooths jumps in a control signal, like portamento between notes. Log takes about the same time for every jump, Lin takes longer for bigger ones. Works as a lag for any control signal.",
        198: "Follows the pitch of a monophonic audio signal and turns it into a pitch signal and a gate. Lets a voice or an instrument play your oscillators.",
        160: "Simple pitch detector that measures the time between zero crossings. Needs a plain waveform with few harmonics. For complex sounds use PitchTrack.",
        115: "Changes level depending on the note played or on a control signal, with a break point and a separate slope on each side. Use it for keyboard scaling, as on FM synths.",
    ]

    private static let osc: [Int: String] = [
        97: "Basic oscillator with six waveforms on buttons: sine, triangle, saw, square and two narrow pulses. Has two pitch inputs. You can change the waveform while playing.",
        7: "General-purpose oscillator: sine, triangle, saw, two kinds of pulse and dual saw. Shape sets the pulse width or the offset between the two saws. Has pitch, FM, sync and shape inputs.",
        9: "Same six waveforms as OscA, chosen from a menu, so it uses less DSP. Pick the waveform in the editor before you play.",
        96: "Lighter version of OscC with fewer modulation inputs. A good choice when you need many simple oscillators.",
        183: "Oscillator with phase modulation, the kind of FM used in the DX7. Stays in tune under heavy modulation, so it suits bells, electric pianos and metallic basses.",
        163: "Six basic waveforms whose shape you bend with one knob, from soft to rich in overtones. Modulating Shape sounds similar to a filter sweep, but without a filter.",
        8: "Oscillator with eight waveforms and an adjustable shape. Turning or modulating Shape gradually adds overtones and changes the character of the sound.",
        164: "Pulse, saw and square sub-oscillator in one module, each with its own level. Pulse width and saw phase can be modulated. Soft makes the sub warmer.",
        13: "Plucked string model: a tuned delay with feedback. It is silent until you feed it a short burst, such as noise through a fast envelope. Decay and damping set how the string rings.",
        196: "Decaying sine started by a trigger. Quick way to kicks, toms, blips and other tuned percussion without a separate envelope.",
        58: "Complete analog-style drum voice: two oscillators, filtered noise, pitch bend and click. Makes kicks, snares, toms and similar rhythm box sounds from one trigger.",
        31: "Noise source, adjustable from bright white noise to a low rumble. The start of wind, hi-hats, snares and breathy sounds.",
        29: "Bright metallic noise made of many detuned pulses. The starting point for hi-hats and cymbals.",
        106: "Noise in a narrow band around the note. The narrower the band, the clearer the pitch, down to a noisy, whistling sine.",
        27: "Makes no sound itself: it sends out a pitch signal. Patch it to several oscillators to tune and modulate them all from one place.",
        180: "Copy of one DX7 operator: a sine oscillator with a rate and level envelope and keyboard scaling. Its settings follow the DX7, so original sounds can be copied by number. Combine several with DXRouter.",
        165: "Connects six Operator modules in the same arrangements as the DX7 algorithms. Pick an algorithm to decide which operators modulate and which are heard.",
    ]

    private static let lfoAndRandom: [Int: String] = [
        26: "LFO with a choice of waveforms, including random ones, and a rate you can modulate. The everyday source of vibrato, tremolo and filter sweeps.",
        190: "LFO with adjustable phase and a reset input, so its cycle can start with the note. The rate can follow the keyboard, a control signal or the clock.",
        24: "Light LFO with waveforms chosen from a menu, using less DSP than LfoA. The rate can be modulated.",
        25: "The most flexible LFO: waveforms with adjustable shape and phase, reset, clock sync and a direction input that can slow, stop or reverse the cycle.",
        68: "Clock for sequencers and other rhythm modules. Runs at its own tempo or follows the Master Clock, which can sync to MIDI.",
        200: "Random signal with adjustable character: Edge goes from smooth glides to hard steps, Step sets how big the jumps can be. The rate can follow the keyboard.",
        202: "Like RandomA, with a second rate input that has its own modulation depth. For random movement whose speed changes.",
        204: "New random value on every clock pulse, with Step setting how big the jumps can be. The Dice button picks a new value by hand.",
        206: "Random value on every clock pulse, with adjustable and modulatable step size. Reset and Seed start the random sequence from a chosen place, so a line can be repeated.",
        205: "Lets clock pulses through at random, by a set probability. Use it to thin out a rhythm or to add occasional accents.",
        208: "Short repeating patterns of random values or gates. A and B choose one of thousands of patterns, Length sets how many steps it has. Same settings, same pattern.",
    ]

    private static let env: [Int: String] = [
        20: "Classic four-stage envelope: attack, decay, sustain and release. Use it to shape volume, filter cutoff or pitch over the length of a note.",
        41: "Opens for a set time and closes at once, with no attack or decay. Makes gates of fixed length. On audio the hard edges can click.",
        55: "Instant attack and an adjustable decay. The quickest way to percussive and plucked sounds, or a short push to pitch or filter.",
        84: "Attack and decay, or attack, full sustain and release, depending on the mode. A light envelope for plucks and simple held notes.",
        46: "Attack, hold and decay after each trigger, whatever the key does. Good for drums and gated sounds that need a fixed length.",
        119: "ADSR with an extra decay stage and break levels. For sounds that fall in two steps, such as pianos and basses with a sharp start.",
        52: "Envelope with four levels and four times, and a choice of the stage that sustains. For shapes an ADSR can't make, also with negative levels.",
        169: "Attack, hold and decay envelope whose times can all be modulated. With very short attack and decay it makes pulses of varying length.",
        23: "ADSR whose attack, decay, sustain and release can each be modulated. For example, shorter decay on higher notes or longer attack on soft ones.",
    ]

    private static let filter: [Int: String] = [
        87: "Clean lowpass without resonance, with slopes from 6 to 36 dB. For darkening or smoothing a signal. Changing the slope briefly mutes the sound.",
        134: "Clean highpass without resonance, with slopes from 6 to 36 dB. For removing rumble and low end. Changing the slope briefly mutes the sound.",
        51: "The main synth filter of the G2: lowpass, highpass, bandpass or band reject, 12 or 24 dB. Both cutoff and resonance can be modulated.",
        92: "Lowpass modelled on classic analog synths, with a narrow, ladder-style resonance peak. Slope is 12, 18 or 24 dB. High resonance lowers the overall level, as on the originals.",
        49: "Lowpass, bandpass and highpass from three outputs at the same time, 6 or 12 dB. Handy for splitting a sound or crossfading between filter types.",
        54: "Resonant filter with no modulation inputs, 12 dB, lowpass, bandpass or highpass. Saves DSP when the cutoff doesn't have to move.",
        125: "Wah pedal effect: a filter swept over the range of a real wah. Patch the mod wheel, an LFO or an envelope follower to Sweep. Works well with overdrive after it.",
        45: "Makes a sound speak vowels, with a morph between three of them. Best with bright waveforms such as saw or pulse, and a little saturation after it.",
        108: "Classic 16-band vocoder: one sound, often a voice, shapes another, usually a synth. The bands can be rerouted for stranger results.",
        103: "One parametric EQ band: frequency, gain and bandwidth. For boosting or cutting one part of the sound.",
        32: "Simple tone control: bass at 80 Hz, treble at 12 kHz and output level.",
        33: "Three-band EQ: fixed bass and treble plus a mid band with adjustable frequency, and output level.",
        102: "Phase filter with one to six notches or peaks, adjustable spread and feedback. Sweep it with an LFO to build your own phaser.",
        162: "Comb filter: a very short delay with feedback, giving a row of evenly spaced peaks. For hollow, metallic and string-like tones. Uses delay memory.",
    ]

    private static let fxAndDelay: [Int: String] = [
        94: "Mono in, stereo out: makes one sound seem like several slightly detuned ones. Quick way to width on pads and strings.",
        192: "Vintage phaser from the Nord Electro, with its typical slow sweep.",
        89: "Vintage flanger from the Nord Electro. Similar to the phaser, but with a sharper, jet-like sweep.",
        118: "Lowers the sample rate and bit depth of a sound. From slight grit to harsh lo-fi with plenty of aliasing.",
        98: "Moves every partial by the same number of hertz, so harmonic sounds turn metallic, much like a ring modulator. Very small shifts give a slow phasing movement.",
        167: "Raises or lowers the pitch and keeps harmonies intact. Use it as a harmonizer, or mix a slight detune with the dry sound for a chorus.",
        63: "Plays the incoming sound faster, slower or backwards, like scratching a record or moving tape by hand. Move Pitch Ratio with a knob or an LFO. Silent in the middle position.",
        12: "Stereo reverb with a choice of room types, time, brightness and dry/wet mix. Usually placed in the FX area, so all voices share one.",
        150: "Stereo compressor: evens out loud and quiet parts. Makes drums and basses punchier and holds a full mix together.",
        172: "Plain delay with one output and a fixed time. No feedback or mix, so patch those yourself.",
        173: "Single delay whose time can be modulated. Short modulated times give vibrato, chorus and flanging.",
        174: "One input, two delayed outputs, each with its own time and time modulation. Good for stereo echoes.",
        175: "One input, four delayed outputs with separate, modulatable times, plus a fifth at the full range. For rhythmic echoes and thick ensemble sounds.",
        181: "Eight evenly spaced echoes of one input, each on its own output. One Time knob sets the distance between them.",
        179: "On every clock pulse it stores the input and moves earlier values one output to the right. Remembers the last eight notes, for canons and note echoes.",
        178: "Stores the input on every clock pulse and plays it back a set number of pulses later. Delays notes and control signals in time with the clock.",
        176: "Ready-made mono echo with feedback, filter and dry/wet mix.",
        177: "Mono echo with feedback, filter and dry/wet mix. Unlike DelayA, its time, feedback and mix can be modulated.",
        182: "Stereo echo with separate left and right times, filter and dry/wet mix. Cross feedback sends echoes from side to side.",
    ]

    private static let shaper: [Int: String] = [
        61: "Cuts off the peaks of a signal at a set level. Hard, digital distortion, and a simple way to limit a signal.",
        62: "Warm, tube-like distortion with four types and modulatable depth. For basses, leads and drums that need more weight.",
        28: "Soft saturation with four curves and modulatable depth. Raises quiet parts more than loud ones and adds overtones smoothly.",
        34: "Bends a signal along one of four exponential curves. Quiet signals get much quieter, so feed it a steady level, such as an oscillator.",
        74: "Folds the peaks of a signal back instead of cutting them. Adds many new overtones, from FM-like tones to deep distortion. Very lively when the amount moves.",
        83: "Applies one of four fixed curves to a signal, with no other settings. Costs little and also reshapes envelopes and LFOs.",
        82: "Removes the positive or negative half of a signal, or flips it to the other side. Full rectifying of a waveform sounds about an octave higher.",
    ]

    private static let level: [Int: String] = [
        43: "A knob that sends out a steady value. Patch it to any input, also to control several modules from one place.",
        188: "Sends out a set value only while its button is held, otherwise zero. A manual trigger or a momentary boost.",
        50: "Sends out a set value while its button is on, otherwise zero. Handy for switching a modulation on and off, with your own label on the button.",
        112: "Adds a fixed amount to a signal, or subtracts it. Use it to move the centre of an LFO or envelope.",
        157: "Changes the polarity of a signal: bipolar to unipolar, positive or negative, and inverted versions. Makes an LFO or envelope fit the input it drives.",
        81: "Turns a signal up or down with one knob, also above its original level.",
        44: "Multiplies two signals. With an envelope it is a VCA that shapes volume, with two audio signals it is a ring modulator.",
        117: "Level Multiplier with a Balance knob: from the clean signal through amplitude modulation to ring modulation. Balance can be modulated too.",
        71: "Turns the loudness of an audio signal into a control signal, with separate attack and release. Lets a drum loop or voice move a filter.",
        189: "Silences a signal while it is quieter than the threshold, with adjustable attack and release. Removes background noise from an external input. Also has an envelope follower output.",
        59: "Sends a gate while the signal is at or above the level you set. Turns an LFO or envelope into rhythm, or audio into triggers.",
        159: "Sends a gate while signal A is at or above signal B. Two LFOs of different speed give changing rhythms and pulse widths.",
        128: "Compares two signals and sends the higher one to Max and the lower one to Min. Makes new shapes from two LFOs or two oscillators.",
        195: "Sets how strongly one signal controls the level of another, with one depth knob. For example, an envelope that fades in an LFO. The 1-m button keeps the signal at full level at zero depth.",
    ]

    private static let mixer: [Int: String] = [
        184: "One channel with a level and an on/off button, plus a chain input to add it to another mixer.",
        185: "One stereo channel with a level and an on/off button, plus chain inputs to add it to another stereo mixer.",
        194: "Mixes two signals, each with its own level and on/off button.",
        66: "Mixes two signals, each with its own level and an invert button. Inverting one input subtracts it from the other.",
        193: "The simplest four-input mixer: adds the signals together, with no level controls.",
        19: "Mixes four signals, each with its own level, plus a chain input for joining mixers. The everyday choice for audio and control signals.",
        123: "Mixes four signals, each with a level and an on/off button, plus a chain input. Pad lowers all inputs by 6 dB.",
        140: "Mixes four stereo pairs, each with one level and an on/off button. Chain inputs join it with another stereo mixer.",
        116: "Adds eight signals together, with no separate level controls.",
        40: "Mixes eight signals, each with its own level, plus a chain input. Pad lowers all inputs by 6 dB.",
        161: "Eight-channel mixer with sliders and on/off buttons that you can name, plus a chain input. Easy to read as the main mixer of a patch.",
        48: "Mixes six mono signals to stereo, each with its own level and pan, plus a master level.",
        47: "Places a mono signal between left and right. The position can be modulated, for example by an LFO for auto-pan.",
        18: "Fades between two inputs. The position can be modulated, so an envelope or LFO can blend one sound into another.",
        113: "Fades a signal between two outputs with one knob or a control signal, for example between a dry path and an effect.",
        114: "Fades between two inputs with one knob or a control signal. Assign the knob to the panel to blend two sounds by hand.",
    ]

    private static let switches: [Int: String] = [
        36: "Lets a signal through only while its button is held. With nothing patched in, it sends 64 units, so it works as a manual trigger.",
        76: "Turns a signal on and off with each click of its button. With nothing patched in, it sends 64 units while on.",
        187: "Chooses the second input only while its button is held, then goes back to the first.",
        100: "Chooses one of two inputs with buttons you can name. Handy for comparing a sound with and without an effect.",
        79: "Chooses one of four inputs with buttons you can name. Each input has its own level.",
        15: "Chooses one of eight inputs with buttons you can name. Each input has its own level.",
        186: "Sends a signal to the second output only while its button is held, then goes back to the first.",
        90: "Sends a signal to one of two outputs, chosen with buttons you can name.",
        88: "Sends a signal to one of four outputs, chosen with buttons you can name. The input has a level control.",
        78: "Sends a signal to one of eight outputs, chosen with buttons you can name.",
        105: "Switches between two inputs when a control signal reaches the value you set. Changes sound by velocity, note or an LFO.",
        17: "Sends a signal to one of two outputs, depending on whether a control signal has reached the value you set.",
        85: "Lets a signal through only while a control signal is between From and To, and sends a gate at the same time. Good for velocity or keyboard zones.",
        124: "Chooses one of eight inputs with a control signal instead of buttons. An LFO, sequencer or random signal can step through them.",
        21: "Sends one signal to one of eight outputs, chosen by a control signal. For example, spreads notes over different sounds.",
        60: "Chooses one of eight inputs with a control signal and can crossfade between neighbours. With a smooth control signal it scans through waveforms or sounds.",
        53: "On each clock pulse it takes the value of the input and holds it until the next one. Noise or an LFO turns into stepped random or repeating patterns.",
        139: "Follows the input while the gate is high and freezes the last value when it goes low. Unlike a switch, it doesn't fall to zero.",
    ]

    private static let logic: [Int: String] = [
        64: "Two logic gates, each combining two on/off signals: AND, OR, XOR and their inverted versions. Builds new rhythms from two clocks or gates.",
        5: "Two inverters that turn on into off and off into on. Fills the gaps in a rhythm, or runs one thing while another is silent.",
        91: "One-bit memory with two modes. D type stores its input on a clock pulse, Set/Reset turns on with one trigger and off with another.",
        69: "Lets through every n-th clock pulse, or switches its output on every n-th one. For half time, bar starts and slower layers from one clock.",
        38: "Turns any trigger into a pulse of a set length, from a fraction of a millisecond to 100 seconds. The length can be modulated.",
        42: "Delays the start, the end or both ends of a gate. Shifts a trigger in time, for swing, flams or delayed envelopes. Handles one pulse at a time.",
        86: "Moves one step to the next of eight outputs on each clock pulse. A simple eight-step trigger sequencer. Patch an output to Rst to shorten it.",
        130: "Counts clock pulses in binary over eight outputs. In practice, clocks at half, quarter, eighth speed and so on, all from one.",
        131: "Turns a control signal into an eight-bit code on eight logic outputs. Patch an LFO in and the bits give related rhythms.",
        132: "Turns eight logic signals into one control value, each input with twice the weight of the previous one. Rhythms on the inputs become stepped melodies.",
    ]

    private static let sequencer: [Int: String] = [
        144: "16 steps with two rows of triggers. The natural choice for drums and rhythm patterns.",
        145: "16 steps, each with its own value, plus a row of triggers. For exact control values, shown as numbers.",
        146: "16 steps with a level for each, plus a row of triggers. For modulation patterns such as filter movement and accents.",
        121: "16 steps of notes, plus a row of triggers. Patch it to an oscillator's pitch input to play a melody or bassline.",
        154: "Sequencer without a clock: the incoming control signal picks the step. Feed it an LFO or any other modulation to scan the pattern in any order. Works as a lookup table too, for example one value per voice.",
    ]

    private static let midi: [Int: String] = [
        141: "Sends a control signal out as a MIDI controller, on the channel and controller number you choose.",
        142: "Sends MIDI program changes on the channel you choose, for example to switch sounds on another synth.",
        143: "Sends MIDI notes with velocity on the channel you choose. Lets a sequencer in the patch play other instruments.",
        147: "Receives one MIDI controller from outside and turns it into a control signal, with a trigger when a new value arrives.",
        148: "Waits for one MIDI note on a chosen channel and sends a gate and velocity. Good for drum pads and for playing parts of a patch from different channels.",
        149: "Receives notes from a chosen range and channel and sends them on to another channel, transposed if you like. Several of them make keyboard splits.",
        57: "Sends and receives the same MIDI controller, so an external controller and the G2 stay in step. The one to use for recording and playing back automation.",
    ]

    /// Tych dwóch instrukcja G2 nie opisuje — teksty z własnych prób.
    private static let physicalModelling: [Int: String] = [
        35: "Excites a physical model, like breath on a reed or a bow on a string. Noisy on its own, so patch it to Resonator. Hidden in the original editor.",
        56: "Physical model of a string or a tube with two outputs. Needs a sound to excite it, such as noise or Driver, and is silent with Decay at zero. Hidden in the original editor.",
    ]
}
