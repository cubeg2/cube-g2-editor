## 1.0.1 — January 2, 2027
**Sorry for another update so soon, guys and girls! I still had a few things to fix and improve.** You can blame xav from electro-music for some of it ;-) Thank you, xav!

Here is everything new in 1.0.1:

**xav's ideas:**
- **The knobs of the G2 follow the module you click.** Press Patch on the G2, then click a module in the editor: the knobs and displays show that module. Shift + arrow keys take you to the next module.
- **Knobs in the right order.** When you assign a whole module, the most important knobs come first and each button sits under its own knob: Mute under the level of its channel, and a whole FltNord, with Resonance, on one page. Auto Assign does the same.
- **Paste Params has a shortcut: ⌘E.** Copy modules with ⌘C, go to another variation and press ⌘E: only the values are copied. It also works between modules of the same type.
- **Your own names on buttons.** Right-click a Mute button of a mixer, a switch or its knob and choose Edit Name: "Kick" instead of "Ch 1", up to 7 letters. The names saved in a patch are now shown on the modules and in Parameter Pages. A narrow button, as in MixFader, shows the beginning; the tooltip and the G2 show the whole name.

**Also new:**
- **As many voices as fit.** ⌘-click the number under Voices and the editor sets the most voices your G2 can play with this patch. When the number is orange because you asked for too many, ⌘-click lowers it to what fits.
- **It's easier to see what you are editing.** The module you clicked has a pulsing white frame, and the knob you turn has an orange one, only while you turn it.
- **Your own frames.** Settings ▸ Display ▸ Frames: color, width, dashes and pulse for clicked modules, selected modules, knobs and dragged modules.
- **Assign menus show which pages are taken:** a page that already has something on it says (used).
- **One selection at a time.** Selecting modules in the Voice area clears the selection in FX, and the other way round: what you see marked is what ⌘C and Delete take.
- **Hold an arrow to keep going.** The arrows under knobs and faders, the octaves of SeqNote, the DrumSynth presets and the arrows beside lists go on until you release the mouse button. One ⌘Z takes the whole change of a knob or fader back.
- **Typing a knob value is stricter.** Double-click a knob, or right-click ▸ Enter Value…: the field takes only the characters that knob uses, and a value outside its scale shows "Value not allowed" with the allowed range. You can type 0,5 as well as 0.5.
- **Color dots in the cable menu.** Right-click a cable ▸ Color shows each color before its name.

**Fixes:**
- ⌘A selects all modules again. xav was right, it did nothing.
- Holding the arrow next to Voices no longer silences the G2 at every number on the way: only the last one is sent.
- The small arrows (Voices, tempo, scale and others) no longer keep going after you release the mouse button.
- Changing Voices or the category while you hear Init, or a sound from the Patch Mutator or the variation fader, no longer takes the G2 to variation 1, where its knobs stopped moving the ones on the screen.
- Deleting a module from the middle of a chain of cables, or disconnecting a cable there, no longer cuts the signal of the inputs behind it: the editor joins the chain again.
- Clicking the small arrows under a knob quickly no longer opens the field for typing a value. A double click on the knob itself still does.
- The small arrows under a knob stop at the end of its scale, also on knobs with fewer positions, such as Threshold in Compress.
- The Delete key removes the selected modules and cables, also on keyboards without a forward delete key.
- In Parameter Overview and Parameter Pages the line next to a module's name ends at its last knob, as on the G2.

## 1.0 — January 1, 2027
**Several G2s at once, a new Sequence Editor, dark looks, module descriptions and much more. Cube G2 Editor is no longer a beta.**

**The first start may take a moment.** The editor draws pictures of all the modules and makes a list of the patches in your folder; the more patches, the longer it takes. It does this once, and from then on it starts and works much faster.

📄 **Shortcuts & Tricks:** a free four-page PDF with keyboard shortcuts and tips. [Join the Cube G2 Discord](https://discord.gg/2kUhfYRa2t) to download it.

**You asked for it:**
- **Several G2s at once.** Choose the G2 you edit in the top bar, or give each its own window. Copy modules between them, and send a patch or a whole performance from one G2 to another. I only have one G2, so if you have two, please tell me how it works.
- **Module descriptions.** Turn on the "i" button above the module list, then point at a module to read what it does.
- **The G2 manual in the editor.** Right-click a module, knob or switch ▸ Open Manual opens the manual on the right page. You need the PDF of the version 1.4 manual; the editor asks for it the first time and can take you to the download page.
- **Duplicate modules.** Option-drag, ⌘D or right-click ▸ Duplicate. Copies keep their settings in all variations and the cables between them. Send to G2 Slot is now ⇧⌘D.
- **Softer colors** in the module list.

**Sequence Editor, rebuilt from scratch:**
- **One window instead of tabs:** sequencers on the left, steps in the middle, and Create with its ideas on the right.
- **Up to 128 steps.** Linked sequencers work as one pattern, and +16 and −16 make it longer or shorter, even while it plays.
- **Listen first, then decide.** Create shows up to twelve ideas; Keep keeps the one you hear, Back returns to what you had.
- **Make a loop** writes chords, drums, bass and melody in the style and mood you choose. Make a song turns the loop into eight sections in variations 1–8.
- **Chords** above the steps, with suggestions you hear when you point at them, ready progressions and 45 ways to play them. + Chord sound adds the modules that play them to your patch. In the All view the chords stand above all the melodies at once.
- **A second melody for the first.** Fit to another writes one that goes with it, and with Auto-fit it follows when you change the first melody or a chord.
- **Help with melodies:** Polish, Answer, Rests and a shape you draw.
- **Plenty of ready material:** 57 note rows, 34 drum kits, 92 world rhythms, 94 scales, and Keep in key, where the G2 itself holds the scale.

**Looks:**
- **Four looks** in Settings ▸ Display: Classic, Old School in the colors of the first editor, Total Dark and Dark Color.
- **Your own colors** in the dark looks, with twenty ready sets and room to save yours.
- **Cables:** saturation, transparency and thickness. ⌘-click Hide switches between full and transparent cables.
- **Signal animation.** ⌘-click Shake Cables shows how the signal flows through the patch.
- A module you drag is shown as its picture.

**Patch Mutator:**
- **A separate one in every slot**, as in the original editor.
- **Amount** shows live how the sound changes, and Next Gen turns the sound you hear into the new Mother with six children right away.
- **Repair sound** softens what came out too harsh: Denoise, Soften, Tune, Dry and Calm. Clean keeps mutations from drifting into noise.
- Save the sound you hear in any box. Store is now called Save.

**Knobs, variations and morphs:**
- **Automatic knob assignment:** Auto Assign, Fill Free Pages and the Assign Wizard.
- **One knob, many modules.** Hold ⌘ to turn the same knob in all selected modules of the same type.
- **Copy to Variation** (right-click) copies one setting or a whole module to another variation, or to all of them: knobs, envelopes, switches and sequencer steps.
- **Morphs window:** every knob under the morphs, their ranges and a count up to 25.
- **Hand Control (experimental).** Move your hand in front of the Mac's camera to turn the morphs, and make a fist to hold the value. Up–down and left–right (X and Y) work best. I haven't tested the other gestures (pinch, tilt, distance from the camera) yet, so please tell me how they work for you. You can record a move and loop it. The camera picture is never saved.
- Select several assignments in Parameter Overview and clear them at once.

**Patch and performance:**
- **Levels window:** meters for the whole patch, the last 30 seconds and a comparison of variations.
- **Perf button** in front of slots A–D switches the G2 between Patch and Performance mode.
- **Find in Patch** (⌘F), and adding a module from the keyboard at the pointer (M).
- Drag across the steps of a sequencer to switch them on or off. Dragging on a button no longer moves the module.
- The editor can offer to save your patch in the G2 when you quit (Settings ▸ General, off by default).
- A patch stays silent until all of it has loaded.
- Tooltips show the hidden gestures of buttons, and a right-click on the window buttons chooses which ones you see.

**Speed:**
- Larger changes to a patch interrupt the sound for a shorter time while it plays.
- DSP Load opens right away, changing slots takes half the time or less, and knobs turn smoothly with the Sequence Editor open.
- Sorting and searching very large patch folders no longer stops the editor.

**Fixes:**
- The editor no longer hangs when you switch the G2 off, and switching it on again does not replace the performance you have open.
- The variation fader and the Patch Adjuster send all the knobs to the G2, not just the first one.
- Changes made while a patch is being sent, or in another slot, always reach the G2.
- Knobs of the previous patch no longer change the one you just opened.
- Overlapping modules are moved apart when a patch is opened.
- Corrected values on the Glide, SeqVal and EnvMulti screens, ⌘C and ⌘V with Voice and FX both visible, and ⌘Z in floating windows.

**What's next?** Much of this list started as one sentence from a user. I would be really grateful for your feedback, especially on the Sequence Editor and Hand Control. Write on [Discord](https://discord.gg/2kUhfYRa2t), [report a problem on GitHub](https://github.com/cubeg2/cube-g2-editor/issues) or fill in the [short survey](https://docs.google.com/forms/d/e/1FAIpQLSeoSqP36jOIYzCsFLuSn4FeuDXhBNf7V5pTh8YGOJLwOELDuQ/viewform).

**Thank you** to the 6 people who bought me a coffee, the 11 people who filled in the survey, and everyone who writes on Discord, tests and reports bugs. The editor is free and will stay free. If you find it useful, you can [buy me a coffee](https://ko-fi.com/cubeg2) too.

---

## 0.1.12 — November 26, 2026
**Big performance update, Sequence Editor upgrades and more.**

📄 **Shortcuts & Tricks:** a free four-page PDF with keyboard shortcuts and tips. [Join the Cube G2 Discord](https://discord.gg/2kUhfYRa2t) to download it.

**Faster and smoother:**
- **Knobs follow the mouse on large patches.** The lag, and knobs that kept turning after you let go, are gone.
- **No more slowing down during long sessions.** The editor was piling up background work with every change to the patch.
- **Patch browser for large libraries.** With 109,000 files the list appears in about 1.5 seconds instead of about 17, once the first scan is done. "Loading patches…" shows while it reads.
- **Spectrum and X-Y no longer freeze the editor** when an audio interface input is selected.

**New: your own keyboard shortcuts**
- **Settings ▸ Shortcuts** now lets you change shortcuts: click a key and press the new one. Menu commands (also those that had no shortcut), slots, variations, the Voice and FX views, the clock, the F5–F8 overlays, patch browsing and the Patch Mutator keys can all be changed — for example slots on the number keys.
- One searchable list with categories, **Find by Key**, filters for changed and unassigned commands, a warning when a key is already taken, and **Restore All Defaults**. The defaults are unchanged.
- The list is complete now: it also shows the fixed keys and mouse gestures, which were missing before. On this page the window stands at the top of the screen and uses its whole height.

**New: undo after loading**
- ⌘Z takes back a loaded patch or performance, and ⇧⌘Z brings it again: files, patches and performances from the G2 banks, Get Active Slot from G2 and New Performance. What comes back is sent to the G2. Loading and New Patch no longer clear the earlier undo history.

**Sequence Editor:**
- **Add sequencer.** In a patch without a sequencer, Add sequencer… opens a sheet: the clock (a new one that follows Run and the tempo of the top bar, one with its own tempo, or a clock already in the patch), the step length (1/32 to 1/4), restart every bar, short or whole-step gate, and which oscillators and envelopes it drives. Filters are not ticked, a slow envelope is flagged, the DSP cost shows before you add, and a poly patch becomes Mono so the pattern plays once. One ⌘Z removes it all.
- **Clock in the Edit tab:** for a note sequencer, a strip above the tools shows its clock and lets you switch between the top bar and its own tempo, change the step length and turn restart every bar on or off.
- **Icons in the toolbars:** Random, Mutate, Humanize, Reverse, Copy, Clear, Loop and the rest have symbols, coloured by kind (orange for the random tools, red for Clear). Labels hides the names in a narrow window.
- **New note and value tools:** Generate ▸ Notes (Markov, Walk, Motif), Arpeggio (chords, scale chords, directions), Curve (shapes for SeqVal / SeqLev / SeqCtr) and Humanize.
- **Presets:** a Rhythm bank of 122 sixteen-step rhythms sorted by role, My patterns for your own notes, rhythms and curves, many more note figures grouped by style, and previous / next arrows. 19 more scales.
- **Euclid:** classic rhythms grouped by tradition, a Kit menu, an Interlock mode, Random for a group of sequencers and a Meeting points strip showing where they hit together.
- **All:** the Lanes tab is now part of All, with cable targets and Add lane. Shift-click and ⌘-click select lanes like in the Finder, double-click opens a lane in Edit, and the window can be made shorter.
- **Edit:** ‹ › arrows step through the sequencers of the slot. Notes outside the piano roll show as outlines, you can drag or scroll the keyboard, and black keys have names. The gate row keeps its size in a low window.
- **Light mode** is easier to read: visible sections, light faders and a darker playhead.

**Other changes:**
- **Slot meters.** A level meter under each slot button A–D shows which slots are actually sounding, not only which are switched on (with a G2 connected).
- **Drag a patch onto a slot.** Drag a patch from the Patches panel (Disk or the G2 banks) onto a slot button A–D, or onto the patch itself, to load it into that slot. A `.pch2` file dragged from Finder onto a slot button goes into that slot too. ⌘Z takes it back, and a slot that was silent goes silent again.
- **Empty slots open switched off.** Opening a `.prf2` no longer lights the buttons of slots that hold no modules, and does not ask you to save for that.
- **Oct** in the slot bar, between Variations and Morph Groups: the patch's Octave Shift with − and + and five LEDs, as on the keyboard's front panel. Handy on the G2 Engine, which has no such buttons. Off by default: turn it on in Settings ▸ Display.
- Parameter Overview has a **Values** button that shows current values instead of names.
- In the Patches panel, search, category and sorting now sit in one row with the tabs.
- A file called like "Name — Author [code]" gives the patch just the name.

**Fixes:**
- **Patch Mutator remembers your changes.** While a child or a Temporary Storage sound plays, changes to Octave Shift and the other patch settings, and to morphs, now stay in that box — made in the editor or on the G2. Before, only module knobs did. ⌘Z returns to the box where the change was made, and knobs with Lock Across Variations move while a Mutator sound plays.
- **A new patch plays in the right octave.** New Patch, New Performance and the empty patch at start had Octave Shift two octaves down, with Sustain and pitch Bend off. They now start with the settings of a factory patch.
- **Variations changed in the editor reach the G2 again.** Sometimes, after a patch was sent, the G2 silently ignored variation changes and other commands for that slot.
- The first click on the patch works right after using the Patch Mutator.
- With a G2 connected, opening a performance no longer mixes in the slots that played before (which could also ask you to save it).
- ⌘X, ⌘C, ⌘V, ⌘A, ⌘Z and ⇧⌘Z work in search and text fields.
- A patch file cut off right after its header shows an error instead of crashing the editor.
- Undoing a morph range change applies to the correct slot.

---

## 0.1.11 — November 16, 2026
This release adds the **Sequence Editor**, a new window for all the step sequencers in a patch, plus a handful of fixes.

**New: Sequence Editor** (right-click a sequencer ▸ Sequence Editor…, or Patch ▸ Sequence Editor, ⌘⌥E, or the button in the top bar)
- **Edit** draws steps (piano roll for SeqNote, bars for SeqVal / SeqLev / SeqCtr, two rows for SeqEvent) with shift, reverse, invert, double, transpose, copy / paste, clear, step locks, scales with snapping, Length and Loop. A **Presets** menu fills the pattern with curves, note figures or drum rhythms.
- **All** shows every sequencer that shares a clock, with Mute / Solo, step probability (Prob %) and edits on several lanes at once. **Lanes** shows each lane with a colour dot for its role.
- **Euclid** shows rings for every sequencer on the clock: layers (the sum of up to four generators), Fill notes, Accent, a Group Euclid (same rhythm, canon or spread over several sequencers) and Lengths (coprime, ratio, phasing, halves or "repeat after N steps") with a counter of when the whole pattern comes round.
- **Random** with Density, **Random steps**, **Mutate**, and **↺ Undo random**.
- **Add lane ▸ Chance** gives a lane a probability per step, played by the G2 itself; **Add lane ▸ Accent** adds a lane for step strength. Both are ordinary modules and cables, so the patch opens in any editor. One ⌘Z removes them. Chance refuses when it would push the area past 100 % DSP.
- The window follows the sequencer you click and the slot you are in, and loads the sequencers when you open a patch. Window settings (locks, scale, Euclid layers, Accent links) are not saved in the patch yet — they are forgotten when you quit.
- Sequencer steps changed by recording on the G2 no longer draw the blue "touched on the G2" frame.

**Fixes and small changes:**
- **Arrow buttons keep working.** The ▲ arrow of every stepper (Master Clock, Voices, Length…) stopped reacting after reaching its top value. Fixed, and holding an arrow now repeats the change.
- **Shift fine-tunes everywhere.** Holding Shift while dragging a knob or a bar gives exact steps in the whole app.
- **No busy cursor over module search.** The spinning cursor over the module list in visual mode is gone (reported on Discord).
- **Cmd+S can save the whole performance.** Optional: General Settings ▸ Saving ▸ "⌘S saves whole performance when open" (off by default, which keeps the original editor's behaviour).
- **Shake Cables** moves the cables further, so the effect is clearly visible.

---

## 0.1.10 — November 14, 2026
This release fixes several bugs found during testing on a real G2, and adds morph limit feedback in the context menu.

**Bug Fixes:**
- **Legacy patches sound like the original.** Patches in format 13–21 (made with the original Clavia editor before 2002) are now converted exactly like Clavia's editor: FilterHP frequency, LFO tempos, Glide times, morph 5↔6 swap with all assignments and dials. Verified 1:1 on 10 reference files.
- **Smoother canvas when sequencers are running.** The editor was sluggish while patches with many sequencers were playing (gas.prf2 and similar). The 0x40 stream is now rate-limited per parameter to 50 Hz, the same way LED and VU streams already were. Noticeable on slower Macs.
- **Finder tags survive saving.** Coloured Finder tags on a patch file no longer disappear after ⌘S, Save As, or Save Performance.
- **Caps Lock and Musical Typing.** Keyboard letters could stop playing notes if Caps Lock changed while the editor was not in front. Fixed.
- **Push buttons held for the full press.** SwOnOffM "On" and similar buttons with Type:Push now stay closed for as long as you hold the mouse button, instead of sending a brief pulse.
- **Large Performance dialog closes on cable unplug.** The "Large Performance" sheet now dismisses when you unplug the USB cable instead of staying open.
- **Save Performance As suggests the right name.** The dialog now suggests the file's own name instead of "Empty perf".
- **Mutator respects the 25-parameter morph limit correctly.** The limit counts distinct parameters, not entries — a parameter assigned to two morph groups now takes just one slot of the 25, matching the original editor.

**New:**
- **Morph Assign menu shows the count.** The "Morph Assign" item in the parameter context menu now shows the current morphed parameter count (e.g. "· 12/25") and greys out when the limit is reached and the parameter is not yet assigned to the focused morph.

---

## 0.1.9 — November 5, 2026
This release is mostly about the G2's own memory: you can now store patches and whole banks in the G2 and tidy its banks from the editor.
- **Save In Synth.** Synth ▸ Save In Synth… stores the patch in the active slot, or the whole performance, at a place you pick in one of the G2's banks. The window shows which banks are empty and lets you name the patch. The editor first sends what you see on screen, so the G2 stores exactly that.
- **Upload Banks to G2.** Synth ▸ Upload Banks to G2… sends a folder of patch (or performance) files into one bank of the G2 — in the order of the folder's .pchList if it has one, otherwise in Finder order. A bank that already holds patches is erased first, and the window warns you before it does.
- **Delete patches and banks in the G2.** Right-click a patch or a bank in the Banks list to delete it from the G2's memory (the editor asks first). ⌘-click and Shift-click select several patches.
- **Empty banks** are collected in a folded "Empty Banks" group at the end of the Banks list. Click one to open Save In Synth on that bank.
- **Get Active Slot from G2 (⌘U).** Synth ▸ Get Active Slot from G2 brings the patch from the slot that is active on the G2 into the editor. The command that sends a patch the other way is now called Patch ▸ Send to G2 Slot (⌘D), so the two directions can't be mixed up.
- **Notes come along from the G2.** Patches read from the G2 when you connect, when you change a patch on the G2's front panel or with Get Active Slot used to arrive without their notes (Textpad), and saving them lost the notes. The editor now asks the G2 for the notes of every slot.
- **Slot buttons are saved with the performance.** Slots switched on with Shift-click and keyboards switched on with Ctrl-click on the slot buttons were forgotten by Save Performance. They are now saved.
- **File ▸ Save Performance As…** saves the performance under a new name.
- **Knobs turned on the G2 are marked in the editor.** A knob you turn on the G2 gets the same focus frame as a clicked one, so the arrow keys fine-tune it next. Every knob turned in the last few seconds keeps its frame. The focus frame is now a moving dashed line, easier to see on a busy module.
- **Copy and paste modules with ⌘C and ⌘V.** ⌘C copies the selected modules (before, it only worked from the right-click menu). ⌘V hangs the copies at the pointer as outlines; click to place them, Esc to cancel. Before, pasted modules landed on top of the originals.
- **Modules dropped into a column make exactly enough room.** A module, a block or a dragged group dropped in the middle of a column now goes before or after the module it lands on, and the column below moves down by exactly its height — no more empty gap above it.
- **Select cables with Shift-click** (they light up in light blue) and press Delete to disconnect them, like Disconnect in the cable menu. One ⌘Z brings them back.
- **The window title shows the name of the performance on the G2** instead of "Nord G2".
- **Synth ▸ Send Controller Snapshot and Dump One work:** the G2 sends the current knob values as MIDI CCs, or the patch as SysEx, from its MIDI OUT.
- The File menu no longer shows greyed-out SysEx save items that don't work yet.

## 0.1.8 — November 4, 2026
Most of this release is about variations, and three of the new features come from the Wish List on the electro-music forum.
- **Variation fader (wish #13).** Under the eight variation buttons in the toolbar there is now a slider that fades smoothly from one variation to the next. Drag the green knob: every dot under a button is a stop, and between two stops you hear a mix of the two neighbouring variations. Knobs and faders glide; switches, waveforms and filter types can't be mixed, so they jump when the slider reaches the next stop. While you drag, the patch shows what is changing on the way to the next stop. Release on a dot and that variation plays as usual; release between two dots and you keep the in-between sound. To keep it, right-click the variation bar ▸ Store Fader Sound To ▸ Variation 1–8. One ⌘Z takes the whole move back. Variations that are identical to the one before them share a stop. The eight variations and the file stay unchanged until you store the sound.
- **The same fader in the Patch Mutator.** It sits under the eight Variations boxes; a box lights up when the slider stands on its dot. Right-click any box (a variation, Mother, Father, a child or Temporary Storage) ▸ Store Fader Sound Here to keep what you hear.
- **Compare Variations (wish #6).** Shift-click a variation button to see on the patch how it differs from the variation that is playing. The button turns turquoise. Everything that is the same in both fades under a light mist. Knobs get a second, turquoise pointer at the other variation's value, buttons and sliders a turquoise outline, and envelope and filter graphs a dashed turquoise curve. Hover a control to see both values, or hold ⌥ to see every difference at once. You can still turn knobs while you compare. Esc, the same Shift-click or a normal click on the compared variation ends it. You can also right-click the variation bar ▸ Compare Variation N With. In the Patch Mutator, Shift-click a Variations box does the same.
- **Lock Across Variations (wish #7).** Right-click a knob, slider or button ▸ Lock Across Variations, and it keeps one value in all eight variations: switching variations no longer moves it, on the G2 too. Locking copies the value of the playing variation to the other seven; Init is left alone. From then on, turning the locked control changes all eight. A small orange padlock marks every locked control. To lock a whole module (or every selected module), use Lock Across Variations in the module's menu. The Init button and Copy Variation leave locked values alone, and the Patch Mutator does not mutate them. The patch file stays a normal .pch2/.prf2 — the editor remembers the padlocks by file name when you save and puts them back when you open the file again. One ⌘Z unlocks and gives every variation its old value back.
- **Vol: one volume for all variations.** Right-click the Vol knob in the toolbar ▸ Set This Volume for All Variations copies the volume of the playing variation to all eight. One ⌘Z undoes it.
- **Voice calculator.** Tools ▸ DSP Load has a new Voices section. It shows how the G2 shares its DSPs between the four slots and how many voices each slot really gets: on a G2 without an expansion board (4 DSP) and with one (8 DSP). When a slot gets fewer voices than its Voices setting asks for, the number turns orange, and a line below says how many voices don't fit. Without a G2 connected the numbers are an estimate; with a G2 connected the Live column shows what the G2 reports.
- **Tell the editor if your G2 has an expansion board:** Settings ▸ General ▸ Your G2 ▸ Expansion board installed (8 DSPs). The G2 does not report it. DSP Load and the patch browser use it.
- **The patch browser warns about big patches.** A red bar next to a file means the patch or performance needs more than your G2 has. Hover a file to see how many voices each slot gets on your G2 and with an expansion board.
- **Voices shows what the G2 really gives you.** When the G2 can play fewer voices than you asked for, the toolbar shows it like the original editor, for example "7 (28)": 7 voices playing, 28 requested.
- **No more clicks when a patch is loaded.** The editor mutes the slot while the G2 loads a patch or a performance and switches it back on as soon as the G2 reports it is ready.
- **Patches from the G2's banks follow "Like the original editor"** (Settings ▸ Connection ▸ Opening a Single Patch): a patch clicked in the Banks list goes to slot A and slots B–D are cleared, as with patch files.
- **Dragging a knob shows one value bubble**, not a second one at the pointer.

## 0.1.7 — October 29, 2026
- **Old patches no longer freeze the G2.** Some patches made with early versions of the G2 OS — for example with a FreqShift module that still has five parameters — froze the G2 every time they were sent. The editor now sends each module only the parameters it has today, like the original editor. The file on disk stays as it is.
- **Old patch files are brought up to date when you open them, like in the original editor.** Retired modules (ClkDivFix) are removed with their cables, missing modes are added, and parameters and cables a module no longer has are dropped together with their knobs, morphs and MIDI CCs. A performance such as Rumbleinthejungl now loads all four slots instead of the G2 refusing one. The file changes only when you save it.
- **Mutator: Not silent really avoids silent children.** With Not silent lit, levels, amplifiers, filter cutoffs, crossfaders, amplitude envelopes and the switches that route the sound to the output move only half as far towards silence; turn the knob next to it up and they stop moving towards silence at all. Everything else mutates as before. With Randomize on patches from other G2 players, silent children dropped from about one in three to one in ten. The knob is greyed out while Not silent is off.
- **The DSP meters count like the G2.** Without a G2 connected, Cycles and Memory now include audio-rate (uprated) modules, connected inputs, module modes, the keyboard and the memory that LFOs, filters and other module groups share — the numbers match what the G2 reports after loading the patch.
- **DSP Load window: no numbers left over from the previous patch.** A slot that gets a new patch drops the old reading, and a slot that is switched off shows "estimated — not playing".
- **Sending a performance after the G2 refused one** no longer leaves slots with nothing but their names.
- **Save dialogs open in the folder of the opened file** — Save As, Save Performance As and Save From ▸ Slot.
- **Connecting the G2 while a single patch is open** switches it to Patch mode, following Settings ▸ Connection ▸ Opening a Single Patch, like the original editor.
- **Module names in the library match the original editor** — for example Mix2-1B is now "Mixer 2-1 B" instead of "Scratch".

## 0.1.6 — October 27, 2026
- **LEDs and meters keep moving after you open a patch from disk.** After switching the G2 on, the first patch opened from disk switches it from Performance to Patch mode. From then on the G2 stopped sending its LED and meter data, so LFO and envelope LEDs and sequencer steps stood still until the G2 was switched off and on. Patches loaded from the G2's own memory were fine. The editor now finishes the mode switch the way the original editor does.

## 0.1.5 — October 26, 2026
- **The Mutator keeps your edits.** If you change a parameter while you listen to a child, that child changes too, so the next Randomize no longer brings the old value back. A SeqNote length set to 8 now stays 8 instead of returning to 16.
- **Mutator: modules added later are mutated too.** Modules you add after breeding (for example SeqLev, SeqVal, ClkDiv or Pulse) now take part in Mutate and Randomize.
- **The Mutator uses the original value range of every parameter.** All 903 module parameters were checked against the original editor. LevConv's Output Type no longer gets values outside its six positions.
- **Clearer message when the G2 goes silent.** When the G2 stops responding during an upload, the bar now suggests switching it off and on (the editor reconnects by itself) instead of blaming a long Textpad note.
- **The tag menu in the Patches drawer is in English**, with a coloured dot next to every colour. Searching for "red" also finds patches tagged in another language in the Finder.

## 0.1.4 — October 25, 2026
- **Big patch folders no longer slow the editor down.** With a folder of thousands of patches open in the Patches drawer, every click anywhere in the window could spin the wait cursor for several seconds, and restarting did not help because the editor reopens the last folder. With 6,500 patches in one folder a click took over 4 seconds; now clicks and stepping through patches are instant again.
- **The patch list appears much sooner after launch.** Reading a library of 45,000 files took almost 7 seconds; it now takes about 1.5. The editor no longer asks macOS about iCloud for every single file when the folder is not in iCloud, and reads the files on all processor cores.
- **Mutator: Exclude From Mutations protects the Power button too.** A module you excluded and switched off came back on with the next Mutate. Modules you exclude by hand now keep what they are playing.

## 0.1.3 — October 24, 2026
Almost everything here comes from the Wish List on the electro-music forum.
- **Building Blocks.** Pick a Building Blocks folder in Settings ▸ General ▸ Folders; the Patches drawer gets a Blocks tab. Drag a block onto the patch and it is inserted where you drop it — modules, cables, values in all variations, names, colours and mixer/switch labels — with everything selected and a single Undo. Any .pch2 works as a block. File ▸ Insert Patch File… does the same without the drawer.
- **Knobs, MIDI CCs and morphs come with a block if you want.** When a block has its own assignments, a small window asks what to bring along (Morphs, Knobs, MIDI CC, Patch settings, Morph knobs) and shows what won't fit.
- **Save your own blocks.** Select modules and choose Save Selection as Block…, or drag the selection onto the Blocks list. Their knobs, MIDI CCs, morphs and morph names are saved too.
- **Type a knob value.** Double-click a knob or choose Enter Value… and type e.g. 0.5s, 500ms, 1.2k, 880 or (64). The arrow keys now show the value tooltip as well.
- **Right-click a multi-value button for a list of all values** (LFO range, Step/Edge, keyboard tracking, the small P+/B−/B/P/N squares). On the small squares the tooltip spells the letter out (B → Bip).
- **Note names in the tooltip** for oscillator tuning, filter cutoff, FltComb and LFO in Rate Hi mode, e.g. "698Hz / F5 ±0 ct". Zero on the oscillator Coarse knob is E4, as the G2 counts.
- **Disconnect cables in bulk:** module menu ▸ Disconnect Cables ▸ All / Inside Selection / To Rest of Patch, and Disconnect All Cables in the background menu.
- **Morphs:** Clear All Morphs (this variation or all), Copy Morph To now copies like the original editor (before, it moved), and morphs can be renamed by double-clicking the name in the morph bar — the name goes to the G2 too.
- **Init 1 / Init 2 asks about unsaved changes** (can be switched off in Settings ▸ General).
- **Open patches from the Finder:** double-click a .pch2 or .prf2, use Open With, or drag it onto the editor window.
- **Fixes:** deleting a module also clears its knob, MIDI CC and morph assignments (a new module with the same number could inherit them), and Undo/Redo keep them in step on the G2; copy and paste keep mixer and switch labels; live LEDs and meters move with dragged modules; tooltips and parameter pages named the FltNord and DrumSynth filter type upside down (LP showed as BR); Download in Settings ▸ Updates now downloads the disk image instead of opening the release page.

## 0.1.2 — October 22, 2026
- **Patches loaded from disk reach the G2 reliably.** Sometimes the G2 kept playing the previous patch while the screen already showed the new one. The editor was dropping a reply from the G2 that arrived at the very moment a read timed out. It now keeps that reply and waits for data as long as the original editor does. If the G2 still stops sending data, the editor reconnects and sends the patch again instead of failing silently. Thanks to Kymeia for the report and the USB log.
- **The Mutator lights the right variation after you switch slots.** With several slots playing, it kept the variation of the previous slot lit, while the toolbar showed the right one.
- **Keys 1–8 (variations) and A–D (slots) work after clicking the Patches or Banks list.** Before, the list kept the keys until you clicked somewhere else.
- **Release notes in the app.** Settings ▸ Updates lists what changed in every version.

## 0.1.1 — October 21, 2026
- **Audio-rate modules sound clean again.** When an audio signal (red cable) goes into a module with blue/red inputs, such as an envelope, the editor switches that module to audio rate and tells the G2. Before, a sawtooth through an envelope in a new patch sounded gritty (aliasing). Patch files saved with 0.1 are corrected when you open them.
- **Cable colours follow the signal.** A cable from a blue/red output is blue while the module runs at control rate and red once it carries audio.
- **An input takes only one output**, as in the original editor and the G2 manual. You can still send one output to as many inputs as you like.
- **When the G2 rejects a patch, you see it.** A bar above the canvas explains what happened, and the next change sends the whole patch again. A very long text note (about 1000 characters or more) is a known cause.

## 0.1.0 — October 16, 2026
- **First public beta.**
