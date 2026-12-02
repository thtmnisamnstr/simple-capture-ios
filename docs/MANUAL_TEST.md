# Manual tests (iPhone and iPad)

Hands-on checks the owner runs at ★ gates. Sections are added by the milestone tasks.

## Library and app shell (M1)

1. Install a fresh build and open the app. Expected: the Library with "No recordings yet", text explaining Record and Import, a large red Record button, an outlined Import button, and Settings at top right.
2. Tap Settings, then Done. Expected: a form sheet opens and closes back to the Library.
3. Make a recording (or import a clip) and finish it. Expected: the editor opens on the new project. Go back: the new project is first in the grid, with poster, length, title and "Today hh:mm".
4. Long-press a card. Expected: a menu with Edit, Export, Rename, Add Yourself and Delete; the editor does not open underneath. Add Yourself is greyed out when the project already has a camera track.
5. Rename to "Morning walk". Expected: the card updates, and in Files › On My iPhone/iPad › simple-capture the folder name follows the title.
6. Delete, then dismiss the dialog. Expected: the dialog asks "Delete “Morning walk”?" and says exported videos are kept; dismissing keeps the project. Delete again and confirm: the project disappears and the empty state returns once no projects are left.
7. Tap a card. Expected: the editor opens. Go back and the list refreshes.
8. Pull down on the grid. Expected: a refresh spinner, and the list reloads.
9. Rotate the iPhone, and use iPad in full screen, Split View and Slide Over. Expected: two columns on a compact-width iPhone, more columns on wide windows, nothing clipped.
10. Set the largest accessibility text size. Expected: one column, Import and Record stacked, titles wrap without clipping.
11. Turn on Dark Mode. Expected: all text readable, and badges show an icon and a word, not colour alone.
12. Turn on VoiceOver and focus a card. Expected: it reads "title, N seconds, date, badges", and the Actions rotor offers Export, Rename, Add Yourself and Delete.
13. Force-quit mid-recording (M2 gate) and relaunch. Expected: the project shows a "Recovered" badge.

### Lifecycle and audio
14. Play the demo in the editor, then open Control Center or take a call, then return. Expected: playback paused while away, the preview redraws, and sound works on the next play.
15. Play while plugging in or removing headphones (or switching Bluetooth). Expected: sound moves to the new route and the playhead keeps moving.
16. Play music in another app, then open simple-capture without playing anything. Expected: the other music keeps playing.

## Record (M2)

1. Fresh install. From the Library tap Record. Expected: a "Record with your cameras" card appears before the iOS camera prompt. Tap Continue, then Allow. Expected: a "Record your voice" card appears before the microphone prompt; tap Continue, then Allow. The back camera fills the screen and the front camera shows as a round bubble at top right, below the time pill.
2. Drag the bubble toward each corner. Expected: it snaps to the nearest corner and never covers the Close button, the time pill, the camera picker or the bottom controls. With VoiceOver on, the bubble offers the "Move to next corner" action.
3. Speak. Expected: the green meter beside the microphone button rises and falls. With VoiceOver, the microphone button reads "Microphone, On, level N percent".
4. Tap Back, then Front, then Both. Expected: the preview switches each time; Both shows the bubble. On a device without two-camera support (the 2018 iPad Pro may be one), only Back and Front are offered.
5. Tap Record in portrait. Expected: Close and the camera picker disappear, the pill shows "Recording 0:0x" and counts up, and the pause button appears. Rotate the device: the interface stays in portrait.
6. Record about 20 s, Pause for 10 s, Resume, record 10 s, then Stop. Expected: while paused the pill shows "Paused" and the time stands still. After Stop, "Saving…" appears, then the take opens in the editor and lasts about 30 s (the pause is not included). The Library shows the take.
7. Repeat step 6 holding the device in landscape. Expected: the take is upright and fills the frame.
8. During a take, open Control Center and close it. Expected: recording continues.
9. During a take, take a phone call (or open another camera app via Siri). Expected: recording stops, a "Your take is saved" card shows "Recording stopped: the camera was needed elsewhere.", and Open Recording opens the take.
10. During a take, swipe home. Expected: the take is saved at once; on return the editor shows it.
11. During a take, force-quit the app from the app switcher. Relaunch. Expected: the take is in the Library with the "Recovered" badge and plays up to about the last second before the quit.
12. Settings → Recording: set Cameras to Front camera, Microphone off, 60 fps. Open Record. Expected: Front is selected, no bubble, the microphone shows off, and no microphone prompt appears. Record 5 s; the take is 60 fps with no sound.
13. On the Record screen tap Back, then close it and open Settings. Expected: Settings now shows Back camera.
14. iOS Settings → simple-capture → turn Camera off. Open Record. Expected: "Camera access is off" with Open Settings (opens the app's iOS settings page) and Close.
15. Turn the Microphone off in iOS Settings, open Record. Expected: the screen opens with the microphone off; tapping the microphone shows "Microphone access is off, so takes have no sound…" with Open Settings.
16. Fill the device until less than 500 MB is free, then tap Record. Expected: "Not enough storage to record. At least 500 MB must be free; N is free now." and no take starts.
17. Set the largest accessibility text size. Open Record. Expected: the pill and camera picker stack vertically with whole words, nothing overlaps, and the bubble sits below the pill.
18. iPad: repeat steps 1, 6 and 17 full screen and in Split View. Expected: the controls are in a right-side column with the picker at bottom left. In a resizable window rotation may not be locked, but the take is upright.
19. Light and dark appearance: open Record in each. Expected: the pill, Close and the cards are readable over both bright and dark scenes.
20. Copy one take to the Mac (Files/Finder file sharing or AirDrop) into the Library folder and open it in the Mac app. Expected: picture, bubble and sound in sync at the start and at the end.

## Editor (M1.5 playback, M3 timeline and clip edits)

Open the demo project or a 30 s recording from the Library.

1. Look at the editor. Expected: top bar with Back, title and length, Undo, Redo, Export; the preview; the transport row (Go to Start, Play, time, scrubber); the timeline with thumbnails and a waveform filling in within a few seconds; the tool strip.
2. Tap Play, wait a few seconds, tap Pause. Expected: plays with sound, picture and sound in step (on the demo the white flash lines up with each click), then pauses.
3. Drag the scrubber, then drag along the timeline ruler. Expected: the playhead follows and the preview shows that moment.
4. Tap the title, enter a new name, tap Rename. Expected: the title changes. After going back, the Library shows the new name.
5. Move the playhead to the middle, tap Split. Expected: the clip splits at the playhead.
6. Tap a clip, then tap Delete. Expected: it is removed and the gap closes (ripple). Playing across the cut has no click.
7. Mark In at 1 s, Mark Out at 3 s, then Cut; move the playhead, then Paste. Expected: the range moves to the playhead. Clear Range removes the shading.
8. Select a clip, tap Speed, pick 2×, play it. Expected: twice as fast with the voice at the same pitch; the length halves.
9. Select a clip, tap Mute. Expected: that clip is silent and the button reads Unmute.
10. Select a clip, drag its edge handle inward. Expected: it trims, snaps to the playhead and other edges with a haptic tick, and the timeline gets shorter.
11. Long-press a clip and drag it after the next one. Expected: a marker shows where it will land; releasing reorders the clips.
12. Select a clip, tap Duplicate. Expected: a copy appears after it.
13. Tap Undo repeatedly, then Redo. Expected: every edit undoes and redoes in order; the buttons turn grey at the ends.
14. Pinch the timeline, use Zoom In/Out/Fit and toggle Snap. Expected: zoom changes smoothly; Fit shows the whole project; Snap reads On or Off.
15. While playing, press Home, wait, then return; repeat with Control Center and with a notification banner. Expected: playback was paused, the preview is back (not black), and Play works with sound.
16. Rotate the device during playback. Expected: the preview resizes without stretching and playback continues.
17. Tap Back, then reopen the project. Expected: every edit is kept (autosaved).
18. Check light and dark appearance, and the largest text size. Expected: both appearances look right; at the largest size nothing runs off screen and the tool strip scrolls.
19. On iPad (landscape, and Split View at 1/3, 1/2 and 2/3): the inspector shows the panels in a right column, chosen from the tool menu, and the tall timeline shows the Text, Video and Sound lanes. At 1/3 width it switches to the iPhone layout.
20. On iPad with a keyboard, press ⌘E. Expected: the Export sheet opens.

## Export (M6)

1. In the Library, long-press a project and choose Export (or open it and tap Export in the editor). Expected: a sheet with Made for, Format (MP4 / MOV / GIF), Video (H.264, HEVC), Quality, Frame rate, Size, Save to (Photos / Files), Presets, and an estimate line above the Export button ("1920 × 1080 · 30 fps · about … · about … s").
2. Change Size to 720p, then Quality to Small. Expected: the estimate updates within a moment each time; Export stays disabled while it is "Estimating…".
3. Choose MP4, H.264, 1080p, Save to Photos, tap Export. Expected: the first time, the system asks for permission to add to Photos (add-only); progress shows "Exporting N% · about N s left", "Keep simple-capture open until the export finishes. The screen stays on meanwhile.", and a Cancel Export button; the screen does not dim. Ends with "Saved to Photos"; the video plays in Photos with sound in sync.
4. Export a five-minute two-camera edit at 1080p30 and time it. Expected: it takes no longer than five minutes (at least 1× real time).
5. Start an export, then pull down Control Center for 5 s and close it. Expected: progress stops while Control Center is up and carries on afterwards; the file is complete.
6. Start an export, go to the Home Screen for 30 s, come back. Expected: the export either continues or says "The export started again from the beginning after the app was in the background." and finishes; the result plays.
7. Choose MOV, HEVC, Save to Files, tap Export. Expected: when done, the Files picker opens; save to On My iPad/iPhone. "Saved to Files"; the .mov plays in Files and on the Mac. Repeat and cancel the picker: "Your export is ready" with "Save to Files…" and "Discard".
8. Choose GIF, Loop Forever, export a ten-second section to Photos. Expected: an animated GIF in Photos that loops.
9. Tap Cancel Export halfway through. Expected: back to the choices with "Export canceled."; no partial file appears in Photos or Files.
10. In Settings > Privacy & Security > Photos, set simple-capture to None, then export to Photos. Expected: a message saying the app can't add to the photo library, and a "Save to Files…" button that still saves the file.
11. Export once as MOV/HEVC/480p, close the sheet, reopen it. Expected: it opens on MOV with HEVC and 480p (last settings per format). Switch to MP4: MP4's own last settings come back.
12. Type a preset name, tap Save Preset; change settings; open Presets (toolbar) and pick the preset. Expected: the settings come back. Delete it from Presets > Delete a Preset.
13. Fill the device until less than 500 MB is free, then tap Export. Expected: it refuses with "There isn't enough free space to export. Free up … and try again."
14. Turn on the largest accessibility text size and VoiceOver; open the sheet. Expected: no text is clipped, the format picker becomes a menu, the estimate appears in its own section, and every control is announced with a label.
15. On iPad (also in Split View and Slide Over), open Export. Expected: a form-sized sheet with the same content; usable at every window size.

## Import and Add Yourself (M7)

### Import
1. Library → Import. Expected: a sheet with "Screen recording" and "Video"; no Photos permission prompt at any point.
2. Tap Screen recording. Expected: the system photo picker shows only screen recordings. Pick a portrait screen recording made with microphone sound.
3. Expected: "Getting the clip from Photos…" (if the clip is in iCloud), then "Preparing the clip…" with a percentage and a Cancel button, then the editor opens on a project titled "Screen recording". It plays upright, at the right length, and you can hear the microphone sound.
4. Import an HDR camera video (iPhone 12 or later, default camera settings) with Video. Expected: a project titled "Video" that looks normal (not washed out or too bright) and plays upright.
5. Import a landscape 4K 60 fps clip. Expected: upright and landscape, smooth 60 fps playback; a long side larger than 3840 is scaled down to 3840.
6. Start an import and tap Cancel. Expected: the sheet returns to the two choices; no new project in the Library.
7. Start an import and swipe home. Come back. Expected: the message "The import stopped because simple-capture left the screen…"; no half-made project in the Library.
8. With less than 500 MB plus the clip's size free, import a clip. Expected: "There isn't enough free space to import this clip. Free up <amount> and try again."
9. Set the largest accessibility text size. Open Import. Expected: the sheet opens full height, words are not clipped, both choices reachable by scrolling. Check light and dark.
10. Open an imported project on the Mac (Files / Finder device sharing). Expected: it opens and plays in the desktop app.

### Add Yourself
11. Long-press the imported screen-recording project → Add Yourself, without headphones. Expected: a confirm screen saying the clip plays silently and "This can't be undone."; camera and microphone prompts only when you tap Start Recording.
12. Tap Start Recording and talk to the camera. Expected: the clip plays muted, the front-camera bubble shows you, the status shows "Recording m:ss of m:ss" and a muted-speaker icon; at the clip's end (or Stop) the editor opens with your camera bubble and your voice added.
13. Check sync: clap on screen while the clip shows a visible event. Expected: your clap and the clip's event line up within one frame in the editor.
14. Repeat on another project (one without a camera bubble) with wired or Bluetooth headphones. Expected: the confirm screen says headphones are connected; the clip plays aloud in the headphones; your voice is recorded without the clip's sound.
15. During a take, unplug the headphones. Expected: the clip mutes at once and the muted icon appears.
16. During a take, leave the app. Come back. Expected: what you recorded so far was added to the project.
17. Try Add Yourself on a project that already has a camera bubble. Expected: "This project already has a camera video…"
18. Largest text size, light mode: start a take. Expected: the status wraps without clipping; the title, Cancel and Stop are readable on the black background.
19. Open the project on the Mac. Expected: the camera bubble and both microphone tracks (original and mic-2) play in sync.


## Editor: camera, frame, sound (M4)

Taken from the desktop editor cases E11-E13 and E26-E33 (engine/docs/MANUAL_TEST.md §10c),
rewritten for touch. Record about 20 s with both cameras and the microphone (Record, mode Both),
talk and move, then stop; the editor opens. iPhone first (Camera, Frame and Audio open as sheets
over the bottom; the preview stays visible), then iPad (the same panels in the inspector column).

| # | Step | Expected |
|---|---|---|
| C1 | Pause; look at the preview | A dashed white outline with four round handles sits exactly on the camera bubble. During playback it disappears. |
| C2 | Drag the bubble around, near the edges, corners and centre lines | It follows the finger, snaps to the margins and centre lines, never leaves the frame. On lift the engine's picture matches the outline. |
| C3 | Undo once | The bubble jumps back to where it was before the whole drag (one step). |
| C4 | Drag a corner handle outwards, then inwards | The bubble grows and shrinks about its centre; it stays inside the frame. Undo: one step. |
| C5 | Pinch on the bubble | It resizes; one Undo restores it. On a small bubble, tap it first (accent outline): pinches are taken from a larger area around it. |
| C6 | Tap the bubble, then tap it again; start playback while selected | Selected (solid accent outline), then not; playback clears the selection. |
| C7 | Camera tool: Show Camera off, on | The camera disappears from the preview and comes back. |
| C8 | Try every Shape; with Rounded, drag Corners | The preview follows; Rounded starts with rounded corners, Square has none. |
| C9 | S, M, L; drag Size | The bubble resizes; one slider drag is one Undo step. |
| C10 | The four position arrows | The bubble goes to each corner, a margin in from the edges. |
| C11 | Drag Zoom up, then Reset Zoom | The camera picture zooms in the bubble, then back to the whole picture. |
| C12 | Mirror, Border, Shadow | The preview follows each. |
| C13 | Move the playhead to the middle; Add at Playhead; move the bubble; play from the start | The bubble glides from the first placement to the second; "2 keyframes". Delete (at that playhead) removes it; Use Everywhere leaves one placement for the whole video. |
| C14 | Turn "Follow the Screen" off | Status line: "Screen and camera can now be edited separately". The timeline's camera lane can be edited on its own. |
| C15 | Select a camera clip, Delete | A striped gap; the screen does not move; playing over it shows the screen with no camera and no microphone. |
| C16 | Select the camera clip after the gap; Camera tool: −1 s, −1 frame, +1 frame, +1 s; also drag it on the timeline | It slides in time and stops at its neighbours and at the start; the camera's mouth and voice stay in step. |
| C17 | Turn "Follow the Screen" on; then Undo | One step: the camera follows the screen again and the screen's gaps close; Undo brings the separate tracks back. |
| C18 | Export while unlinked | The export matches the preview: camera gaps and the slid clip. |
| F1 | Frame tool: each shape Original, 16:9, 4:3, 1:1, 4:5, 9:16 | The preview reshapes; the recording sits inside with the background around it; the camera stays inside the frame. |
| F2 | Picture: Fill, then Fit | Fill crops the recording to fill the frame; Fit shows all of it. The caption says which. |
| F3 | This Section (or Picture Position): Fill; drag Keep left–right and top–bottom; Default | The section under the playhead fills the frame and the crop moves; Default follows the frame setting again. |
| F4 | Each colour and each gradient | The background around the recording changes; the chosen swatch has a check mark. |
| F5 | Picture…; choose a portrait HEIC photo from the library | The background becomes that photo, upright, filling the frame. No Photos permission prompt appears. The summary says "Image". |
| F6 | Export 1080p; open the project on the Mac (Copy to Mac, or Files) | The export and the Mac editor show the same frame shape, background picture and section framing. |
| S1 | Audio tool: drag Microphone volume down to −20 dB; play | Quieter; the label shows "−20 dB". One Undo restores it. |
| S2 | Turn Microphone off; play; Reset to 0 dB is disabled while off | Silent; "Muted". On again: back at the same volume. Reset to 0 dB returns the level to 0 dB. |
| S3 | On an imported clip (Device sound) | The track is listed as "Device sound" and behaves the same. |
| S4 | Export | The export follows the mix. |
| A1 | Largest text size (Settings → Accessibility → Larger Text), light and dark | Every panel scrolls; nothing clipped or overlapping; selected shapes, sizes, swatches and fit buttons are marked by more than colour. |
| A2 | VoiceOver on the preview: swipe to "Camera bubble"; swipe up/down; actions rotor | Says where it is and its size; swipe up/down resizes; "Move to top left" etc. move it. |
| A3 | iPad: Stage Manager, narrow and wide windows | The panels switch between sheet and inspector with the window width; the bubble outline stays on the camera after every resize. |

## Editor: text, blur boxes and Remove Silences (M5)

On a device, in the editor with a recording that has speech with a few pauses (or the demo
project from Settings > Lab). Run each case on iPhone (tools open as sheets) and on iPad (the
same panels in the inspector column).

### Text

| # | Step | Expected |
|---|---|---|
| T1 | Text tool → Add Text at Playhead | "Your text" appears near the bottom for 3 s from the playhead, selected (yellow box with four corner dots and a round handle above); a Text item appears on the Text lane |
| T2 | Double-tap the text in the preview; type "Hello 👋 world"; tap Done | The keyboard opens with the caret over the text; the preview updates as you type; the emoji is in colour |
| T3 | Type in the panel's text field instead | Same result; one Undo removes the whole typing |
| T4 | Try each style preset (the buttons show their look) | Each looks like its button; Box and Inverted put a rounded box behind the lines; Merged joins the boxes of several lines |
| T5 | Change family (only the bundled families are listed), weight, Italic, All Caps, size, alignment, line height, letter spacing, opacity | The preview follows; heavy weights are real weights; Italic is greyed out for a family without italics |
| T6 | Drag the size slider all the way, release; Undo | One Undo puts the size back exactly |
| T7 | Text colour: tap a swatch; Custom Colour → use the picker's eyedropper on the preview | The fill uses it; the chosen swatch has a check mark |
| T8 | Gradient on; set the end colour and the angle | The fill is a gradient at that angle |
| T9 | Outline, Shadow, Glow on, each slider and colour | The preview follows; off removes each |
| T10 | Background: Lines, then Merged; colour, opacity, corners | A box behind each line, then one box; Text colour still changes only the letters |
| T11 | Drag the text in the preview past the middle and the thirds | Pink guides appear and it snaps to them; Undo puts it back in one step |
| T12 | Pinch the text; then twist it with two fingers | It scales; it rotates and snaps at 0°, 15° and 90° |
| T13 | Drag a corner dot; drag the round handle | Scales; rotates |
| T14 | Place: Top, Middle, Bottom; Scale and Rotation sliders | The text jumps to each place; scales; rotates |
| T15 | In: Typewriter, Out: Slide down, Loop: Pulse; play | Letters appear one by one, the text pulses, then slides away; the boxes hide while playing |
| T16 | On a 3 s text set In to Fade and drag its duration to the end; add a 1 s Out fade | The In slider reaches 3 s; a note says they share the clip (2.25 s, then 0.75 s) |
| T17 | Drag the text item and its edges on the Text lane | It moves and retimes; the panel's "Shows" times follow |
| T18 | Add two overlapping texts; Bring to Front / Send to Back | The chosen one draws above or below the other |
| T19 | Duplicate; Delete | A copy follows the original on the lane; Delete removes the selected one |
| T20 | Delete a range covering a text; Undo | The text goes with it; Undo brings both back |
| T21 | With VoiceOver on, select the text in the preview and use the rotor's actions | Type Text, Move Up/Down/Left/Right, Larger, Smaller, Rotate Left/Right each work |
| T22 | Largest Dynamic Type size; dark and light appearance | Every control in the panel is readable and reachable; nothing is clipped |

### Blur and black boxes

| # | Step | Expected |
|---|---|---|
| B1 | Pause on something private; Blur tool → Add Box | A box appears over the middle of the screen for 3 s and the preview shows a mosaic there; a Blur item appears on the Blur lane |
| B2 | Drag the box over the private part; drag a corner to resize it | The preview follows; the camera bubble and text stay on top |
| B3 | On the box's bar (or the panel's Look) choose Black | The area turns black; Blur turns it back |
| B4 | Draw Box, then drag across another area of the preview | A new box covers exactly what you dragged across, from the playhead |
| B5 | Change the frame to 9:16 | The box stays on the same screen content |
| B6 | Drag the Blur item's edges on the lane; cut a range before it; Undo | It moves and ripples like text; Undo restores it |
| B7 | Delete Box (bar or panel) | The box is gone; Undo brings it back |
| B8 | Export | The video hides the area for exactly that stretch |

### Remove Silences

| # | Step | Expected |
|---|---|---|
| S1 | Silences tool | After a moment the level is set to the suggested value; the pauses are shaded on the timeline; the panel lists each one and says how many and how long in total |
| S2 | Move the level; pick 0.5 s, 1 s, 2 s | The count, total, list and timeline shading update |
| S3 | Tap "Use the Suggested Level" (shown when the level is not the suggested one) | The level goes back to the suggestion |
| S4 | Tap a found silence in the list | The playhead jumps there |
| S5 | Remove Silences | The marked pauses are gone in one step; speech keeps a short breath at each cut; "Removed N silences" shows under the timeline; one Undo brings them all back |
| S6 | Mute the system audio track in Audio, open Remove Silences again | Only the microphone counts |
| S7 | Close the tool | The shading leaves the timeline |
