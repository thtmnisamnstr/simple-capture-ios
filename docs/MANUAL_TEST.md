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

## Screen recording (ADR-058)

1. Open Record. Expected: it opens on Screen, with Screen, Camera and Screen + Camera at the top, Entire Screen or Selection, and the red Record button.
2. Tap Record. Expected: the iOS screen-recording sheet lists simple-capture; turn the microphone on, tap Start Broadcast. After the countdown the Record screen shows "Recording 0:0x" counting up.
3. Go to the Home Screen, open two other apps, play a video with sound, speak. Come back to simple-capture and tap Stop, then Stop Broadcast (or stop from the red indicator). Expected: "Saving your screen recording…" then the editor opens a "Screen recording" project: the other apps, upright, the apps' sound and your voice in sync.
4. Record about 5 s in each of the four orientations, holding the device still from before you tap Record until after Stop: portrait, landscape with the camera on the left, landscape with the camera on the right, and upside-down portrait (iPad; on iPhone where the Home Screen turns). Do it once on an iPhone and once on an iPad. Expected: each recording is upright in the editor, in Add Yourself and in an exported MP4, and fills the frame (ADR-076). If one is not, copy that project's `project.json` and note its `recording.ios` `orientation` and `natural_px` with the orientation you held.
4a. Start a screen recording in portrait, turn the device to landscape for a few seconds, turn it back, Stop. Expected: the recording keeps the portrait turn throughout (the landscape part is shown sideways, not cropped), and `recording.ios` lists the turns under `orientation_changes`.
5. Choose Selection, drag the box over the top half, Done, record. Expected: the project shows only that part of the screen.
6. Start a screen recording from Control Center (long-press Screen Recording, choose simple-capture). Expected: when you next open simple-capture, the recording is saved and the editor opens.
7. Record for 10 minutes on the largest iPad screen. Expected: the recording does not stop by itself (the extension stays under iOS's memory limit) and the project is 10 minutes long.
8. Screen + Camera, Back, on an iPhone or an iPad without M1: record 15 s. Expected: after saving, Add Yourself opens with "The back camera and microphone …"; record yourself; the bubble is not mirrored. When it ends the editor opens with the camera bubble already there (no editor shows before it, ADR-077). Repeat and tap Cancel in Add Yourself: the editor opens on the screen recording alone.
9. Screen + Camera, Front, on an iPad with M1 or later: the bubble shows your camera live. Start, switch to another app. Expected: your camera stays in a Picture in Picture window; after Stop the project has the camera bubble, mirrored and in sync with the screen.
10. Open the project on the Mac (Copy to Mac or Files). Expected: it opens as a screen recording; a Selection project's source reads as a region.
11. While recording, come back to simple-capture and tap Stop. Expected: the Screen Broadcast sheet opens; Stop Broadcast saves the recording and the project opens.
12. Choose Selection. Expected: the preview shows a Home Screen drawing with everything outside the box greyed; Adjust Selection shows the same.
13. Record several minutes with Screen + Camera, come back, and lock the phone while it says "Saving your screen recording…". Unlock. Expected: no error; it is saved by itself, with the camera.
14. Record several minutes, come back and leave the phone alone. Expected: the screen stays on until the recording is saved.

## Record (M2)

1. Fresh install. From the Library tap Record. Expected: a "Record with your cameras" card appears before the iOS camera prompt. The card has only Continue. Tap it, then Allow. Expected: a "Record your voice" card appears before the microphone prompt; tap Continue, then Allow. The back camera fills the screen and the front camera shows as a round bubble at top right, below the time pill.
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
14. iOS Settings → simple-capture → turn Camera off. Open Record. Expected: "Camera access is off" with Open Settings (opens the app's iOS settings page), Record the Screen Instead (switches to screen recording) and Close.
15. Turn the Microphone off in iOS Settings, open Record. Expected: the screen opens with the microphone off; tapping the microphone shows "Microphone access is off, so takes have no sound…" with Open Settings.
16. Fill the device until less than 500 MB is free, then tap Record. Expected: "Not enough storage to record. At least 500 MB must be free; N is free now." and no take starts.
17. Set the largest accessibility text size. Open Record. Expected: the source and the cameras are menus that show the chosen one, nothing overlaps, and Record, Pause and Delete are on the screen upright and sideways.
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
16. Export to Photos, then tap Share… under "Saved to Photos" and send it with AirDrop and Messages (ADR-099). Expected: the same video arrives; Done closes the sheet.
17. Choose Made for: TikTok, Instagram Reels, YouTube Shorts and YouTube in turn, for a 60 fps recording. Expected: the line under it says what each asks for; the first three make a vertical video of a wide project, which stays wide; Frame rate says 60 fps. A video longer than 3 minutes says it is too long for Shorts. Upload one to each app: it is taken as it is.
18. On a copied project add `"uses": [{"id": "test", "name": "music"}]` at the top level of `project.json` in the Files app or on a Mac; open it, then Export (desktop ADR-103). Expected: "Made with a newer version" under the timeline; tapping it, and the export sheet, say it uses music, which this version can't show or export. The export works.

## Copy an export (ADR-079)

- **CE1:** Export a project with Save to "Exports (for your devices)". On the result, tap Copy. Expected: it reads "Copied"; in Messages or Mail, Paste attaches the video (iOS may ask to allow pasting).
- **CE2:** Exports › a video's ⋯ menu › Copy. Expected: "“name” is copied. Paste it in another app."; paste in Files (a folder › long-press › Paste) makes the same file. Repeat with a GIF.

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
11. Long-press the imported screen-recording project → Add Yourself, without headphones. Expected: the camera and microphone prompts (first time only), then the project's first frame framed as in the editor, your camera live in a round bubble at the bottom right, the text saying the clip plays silently and "This can't be undone." (ADR-084).
11a. Drag the bubble to the top left, pinch it larger, then drag a corner. Expected: it follows your finger, snaps near the margins and centre lines and never leaves the frame. With VoiceOver, swiping up and down on "Camera bubble" changes its size and the Actions rotor moves it to each corner.
11b. Tap Start Recording. Expected: the clip plays inside the same frame with your bubble where you put it; at the end the editor opens with the bubble in that place and size, and an exported MP4 shows it there too.
11c. On the iPad in portrait: Record → Screen + Camera (the camera recorded right after), record 10 s, Stop Broadcast. Expected: Add Yourself shows the screen recording's first frame upright; place the bubble and record; the editor opens at once with the camera where you put it (it no longer appears 15-30 s later). Repeat and tap Cancel instead: the editor opens on the screen recording alone (ADR-077).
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

### Zooms and the frame (ADR-095)

| # | Step | Expected |
|---|---|---|
| ZF1 | Pause on small text; Zoom tool → Add Zoom; play | The picture moves in over about 0.7 s, stays, and moves out; a "Zoom 1.8×" item is on the Zoom lane |
| ZF2 | With the zoom selected, drag the picture, then pinch it | It follows the finger and stops at its edges; the size changes; one Undo each |
| ZF3 | Add Zoom again at the same place | "There is a zoom here already, or no room for one." |
| ZF4 | Open a project copied from a Mac that recorded clicks; Zoom to Clicks; change one zoom; Redo Zoom to Clicks | Zooms where it was clicked; the changed one stays as it is. The button is not there for a recording made on the phone |
| ZF5 | Frame: Space around, Round corners, Shadow, with a gradient background | The picture sits in the background with round corners and a shadow; all at 0 % looks as before |
| ZF6 | Zoom in with space, corners, a blur box and a drawing on the picture; export | The zoomed picture stays inside its rounded frame; blur and drawing stay on what they cover; the export looks the same |
| ZF7 | Copy the project to a Mac and open it | The same zooms and frame there |

### Draw (ADR-096)

| # | Step | Expected |
|---|---|---|
| DR1 | Draw → Arrow; drag from empty space to a button | An arrow points where the drag ended, for 3 s from the playhead |
| DR2 | Drag the arrow; drag each end | It moves; the end follows the finger; one Undo per drag |
| DR3 | Box and Highlight; change color and thickness; draw another | Each looks as chosen; the next one of that shape has the same style |
| DR4 | Choose a shape and tap the preview once | Nothing is drawn; the shape is still ready |
| DR5 | Cut a range before a drawing; change the speed; export | It stays on the same moment and the same spot |
| DR6 | VoiceOver: Draw → Box, double-tap the drawing area, then the box's actions | A box in the middle; Move, Taller, Wider and Delete work |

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

## iPad, keyboard, any window size, accessibility, icon (M8)

Devices: an iPad with a Magic Keyboard or any Bluetooth keyboard and a trackpad or mouse, and an
iPhone. Open a recording of about 20 s with both cameras, or the Lab's demo project.

### Keyboard shortcuts (iPad, M8.2)

The editor's keys mirror the desktop editor (engine/ui/src/routes/Editor.svelte `onkeydown`).
They are menu commands: hold ⌘ to see them, or open the iPadOS menu bar (Edit, Playback,
Timeline). While a text field has focus, letters, Space and arrows type into it; ⌘Z, ⌘X, ⌘C,
⌘V and ⌘A act on the field.

| Keys | Menu | What it does |
|---|---|---|
| Space | Playback → Play or Pause | Plays or pauses. |
| J | Playback → Play Backward | Plays backward; again for 2× and 4×. |
| K | Playback → Stop | Stops J/L playback and playback. |
| L | Playback → Play Forward | Plays; again for 2× and 4×. |
| ← / → | Playback → Back/Forward One Frame | Pauses and moves one frame. |
| ⇧← / ⇧→ | Playback → Back/Forward One Second | Moves one second. |
| ↑ / ↓ | Playback → Previous/Next Cut | Moves the playhead to the previous or next clip boundary (or the end). |
| Home / End | Playback → Go to Start/End | Start or end of the timeline. |
| S | Timeline → Split at Playhead | Splits (every track while linked). |
| Delete or Forward Delete (fn-Delete) | Timeline → Delete | Deletes the selected blur box, zoom, drawing, picture, sound or text (when no clip or range is selected), else ripple-deletes the clips or range. Forward Delete has no menu item of its own (ADR-074). |
| I / O | Timeline → Mark In / Mark Out | Sets the range start / end at the playhead. |
| Esc | Timeline → Clear Selection | Clears the selection and the range. |
| T | Timeline → Add Text | Adds text at the playhead and opens the Text tool. |
| P | Timeline → Add Picture | Opens the Pictures tool to choose one. |
| B | Timeline → Add Blur Box | Adds a blur box at the playhead and opens the Blur tool. |
| Z | Timeline → Add Zoom | Adds a zoom at the playhead and opens the Zoom tool. |
| D | Timeline → Draw on the Screen | Opens the Draw tool with the last shape ready to draw; again or Esc puts it away. |
| N | Timeline → Snapping | Turns snapping on or off. |
| ⌘= / ⌘- | Timeline → Zoom In / Zoom Out | Zooms the timeline. |
| ⌘E | Timeline → Export… | Opens the Export sheet. |
| ⌘Z / ⇧⌘Z | Edit → Undo / Redo | Undo and redo. |
| ⌘C | Edit → Copy | Copies the selected text or picture, else the selected clips or range. |
| ⌘X | Edit → Cut | Cuts the selected text or picture, else the clips or range. |
| ⌘V | Edit → Paste | Pastes a copied text or picture at the playhead (when no clip or range is selected), else the copied clips. |
| ⌘D | Edit → Duplicate | Duplicates the selected text or picture, else the selected clips. |
| ⌘A | Edit → Select All | Selects every clip. |

| # | Step | Expected |
|---|---|---|
| K1 | In the editor, hold ⌘ | The list shows the Edit, Playback and Timeline commands with their keys. |
| K2 | Press each key in the table, in order, watching the preview, timeline and status line | Each does what the table says. Undo after each edit restores it. |
| K3 | L, L, L; then J, J; then K | Forward 1×, 2×, 4×; backward 1×, 2×; stop. The picture follows at each speed. |
| K4 | T, then tap the text's field in the Text tool and type "Sit still" with spaces | The letters go into the field: no split (S), no new text (T), no playback (Space). ⌘A, ⌘C, ⌘V and ⌘Z edit the field's text. |
| K5 | Open Export (⌘E), press Space and S | Nothing happens in the editor behind the sheet. Close it; the keys work again. |
| K6 | In the Library (no editor), open Rename on a project; ⌘A, ⌘C, ⌘V in the name field | They act on the field as usual. |
| K7 | iPhone with a keyboard | The same keys work with a tool sheet open. |
| K8 | Hold ⌘V, T and ⌘Z for two seconds each; then hold → and ⌘= | ⌘V, T and ⌘Z act once a press (ADR-112). → and ⌘= go on while held. |
| K9 | End, then T | A short text at the very end. Its In and Out Duration sliders are there and can't be moved. |

### Pointer (iPad, M8.2)

| # | Step | Expected |
|---|---|---|
| P1 | Move the pointer over the editor's top bar, transport, zoom, Snap and the tool strip | Each button highlights under the pointer. |
| P2 | Over a timeline clip's edge; over the ruler; over a clip | A vertical beam on edges and the ruler; the clip under the pointer is highlighted. |
| P3 | Over a Library card and the Import button | The card lifts; Import highlights. |

### Editor layout at any size (M8.1, M8.3)

| # | Step | Expected |
|---|---|---|
| L1 | iPad portrait, then landscape | Preview top left, inspector on the right with the tool's name and a "Tools" menu, the strip and the tall timeline with every lane (Text, Blur when there are boxes, Screen, Camera, each sound track) across the bottom. |
| L2 | In the inspector, open each tool from the Tools menu and from the strip; scroll each panel | The panel changes; long panels (Text with an item selected, Frame) scroll inside the column; nothing is cut off; there is no Done button. |
| L3 | Stage Manager or Split View: make the window narrow, then wide, then short | Narrow: the iPhone layout with tool sheets. Wide: the inspector layout. A short window shows only the lanes of the selection and the open tool instead of every lane. |
| L4 | iPhone: open Camera, Text, Blur and Audio from the strip | The sheet opens at its small height; above it the preview, transport and the timeline with the tool's lane (Camera lane for Camera, Text lane for Text, Blur lane for Blur) stay visible and usable. Drag the sheet up: it covers the timeline; down again: the layout returns. |
| L5 | iPhone landscape (and iPhone Pro Max landscape, which is regular width), with and without a tool open | The top bar, preview, transport, timeline and strip all fit (no zoom row; pinch to zoom). A tool sheet covers the editor at full height; Done returns. On Pro Max the inspector sits beside the preview. |
| L6 | iPhone Duo: folded (cover screen) and unfolded, each screen; fold and unfold with the editor open | Library, Record and Editor lay out for the width they get; unfolded, the editor switches to the inspector layout when the width is regular. (The simulator only showed the cover screen to `simctl`, so this is unchecked by the agent.) |
| L7 | iPhone, largest text, open Text and Camera from the strip | The top bar stays below the status bar; the sheet may cover the lower lanes instead. |

### Accessibility (M8.4)

| # | Step | Expected |
|---|---|---|
| X1 | VoiceOver on, swipe through Library, Record, Editor, each tool panel, Export, Import, Settings, Add Yourself | Every control is spoken with a name; the editor order is top bar, preview, transport, timeline controls, timeline, tool strip (inspector after the preview on iPad). |
| X2 | Settings → Accessibility → Display & Text Size → Larger Text, largest size; every screen | Text grows; nothing clipped or overlapping; panels and sheets scroll. |
| X3 | Settings → Accessibility → Motion → Reduce Motion on; play and pause in the editor, move the Record bubble, watch the mic meter, fling the timeline | The play button changes without an animation; the bubble jumps to its corner; the meter does not animate; the timeline stops where the finger lifts. |
| X4 | Light and dark appearance on every screen | No black-on-black or white-on-white. |
| X5 | Settings → Accessibility → Display & Text Size → Increase Contrast on; look at panel hints and footers | Hints and footers get darker (the system's secondary colour), still readable in light and dark. |
| X6 | Touch and hold a tool strip button, Undo, or Snap at the largest text size | The Large Content Viewer shows the button's symbol and name. |

### Icon, launch screen, name (M8.6)

| # | Step | Expected |
|---|---|---|
| I1 | Home screen in light mode | The green icon with the white bracketed S and the red dot, filling the rounded shape (no second rounded square inside it). The name under it reads "simple-capture". |
| I2 | Home screen → Edit → Customize → Dark, then Tinted | Dark: the glyph on a near-black green. Tinted: the glyph in the tint colour on black, the dot a little dimmer. |
| I3 | Launch the app cold, in light and in dark | A plain screen in the system background colour, then the Library. |
| I4 | Spotlight and Settings → simple-capture | Same icon and name. |

## TestFlight smoke test (M11)

Run on a TestFlight build (not a debug build from Xcode) on an iPhone and on an iPad, with
Wi-Fi and cellular data on. About 20 minutes per device. Remove any earlier copy of the app
first so every permission prompt appears again.

1. Install simple-capture from the TestFlight app and open it. Expected: the Library opens on
   its empty state explaining Record and Import; no permission prompt of any kind, and no Local
   Network prompt.
2. Settings (gear) > About. Expected: the version reads 0.1.0 with the build number you uploaded.
   Open Privacy Policy. Expected: it says the app never connects to the internet, that a project
   copied to your own Mac uses only the local network, that recordings leave the device only when
   you export or copy them, and that device backups include them. Open Licenses. Expected: the
   list scrolls and each entry opens.
3. Tap Record. Expected: the camera and microphone prompts appear now, with the usage text from
   the Info.plist. Allow both. Record 20 s in Both (Back or Front on a device without two
   cameras at once), pause for 3 s, resume, stop. Expected: the editor opens; the take plays with
   sound and the camera bubble; the paused part is not in it.
4. In the editor: split a clip, delete a part, Undo, Redo; add a text box and a blur box; change
   the frame to 9:16. Expected: the preview shows every change; leaving and reopening the
   project keeps them.
5. Export as MP4 (H.264) to Photos. Expected: the Photos prompt says add-only; the export
   finishes with "Saved to Photos" and plays in Photos with sound in sync. Export as GIF to Files.
   Expected: the Files picker opens and the GIF animates in Files.
6. Make a 10 s screen recording with Control Center's Screen Recording. In the Library tap Import
   > Screen recording and pick it. Expected: no Photos permission prompt; the editor opens on an
   upright "Screen recording" project.
7. Touch and hold that project > Add Yourself > Start Recording, talk for 5 s, Stop. Expected: a
   camera bubble and your voice are added in sync.
8. Turn on Airplane Mode (Wi-Fi off too) and repeat steps 3 to 5 quickly. Expected: everything
   works the same; nothing says it needs a connection.
9. Settings > Copy to Mac (when that feature is in the build). Expected: the Local Network prompt
   appears only when you start pairing, never earlier in this test. Answer it as you like.
10. Settings app > simple-capture. Expected: Camera, Microphone, Photos (and Local Network if you
    paired) are listed; no Tracking switch is offered.
11. Files app > On My iPhone (On My iPad) > simple-capture. Expected: one folder per project.
12. Largest accessibility text size and dark mode: open the Library, the editor and Settings.
    Expected: nothing is clipped or unreadable.
13. Force-quit the app during a recording, reopen it. Expected: the take is in the Library with
    the "Recovered" badge and plays.
14. A day after this run, open App Store Connect > TestFlight > Crashes. Expected: no crash from
    this build.

## Copy to Mac (M9, Gate D6)

Needs the Mac app's device-link support (desktop D6), the iPhone or iPad and the Mac on the same
Wi-Fi network. Until D6 exists, only steps 1-4 and 14-16 can be run; the pull itself has been
proven only against a test client over loopback in the simulator.

1. Fresh install. Open Settings. Expected: a "Copy to Mac" row reading "Off". No Local Network
   prompt has appeared since launch.
2. Tap the row. Expected: the Copy to Mac screen with one switch, off, and a footer saying nothing
   goes to the internet. No pairing controls yet.
3. Turn the switch on. Expected: iOS asks "simple-capture would like to find and connect to devices
   on your local network" with the text "simple-capture uses the local network only to copy your
   recordings to your own Mac." Allow. The status reads "Ready. Open simple-capture on your Mac to
   copy recordings.", "No Macs yet." and a "Pair a Mac" button appear.
4. Turn it off, then on again. Expected: no second prompt; the status returns to Ready.
5. On the Mac, start adding an iPhone so it shows a pairing QR code. On the phone tap Pair a Mac.
   Expected: a camera prompt the first time (explained by the existing camera text), then a
   viewfinder with "Point the camera at the code on your Mac."
6. Point at the Mac's code. Expected: the scanner closes by itself; the status reads "Waiting for
   <Mac name>. Keep this screen open." with a spinner and Cancel Pairing.
7. Expected within a few seconds: the Mac reports the phone paired; the phone lists the Mac under
   Paired Macs with today's date and the status returns to Ready.
8. Scan a random QR code (not from the Mac). Expected: nothing happens; the scanner keeps looking.
9. On the Mac, open the copy sheet. Expected: the phone's recordings appear with titles, lengths and
   posters; a take being recorded shows as recording and a project open in the phone's editor shows
   as busy and cannot be copied. The phone's status reads "Connected to your Mac." and its screen does
   not dim while connected.
10. Copy a recording. Expected: the phone shows "Copying “title” to your Mac…", then "“title” is on
    your Mac."; the Mac's Library gains the project with the same title and plays it. Back in the
    phone's Library, the card has an "On your Mac" badge (icon and words). The phone still has the
    project.
11. Start a large copy and swipe up to the Home Screen on the phone. Expected: the Mac says
    "Paused: open simple-capture on your iPhone". Reopen the app: the copy resumes by itself and
    finishes; the Mac's copy plays.
12. Pull down Control Center during a copy, then dismiss it. Expected: the copy pauses and resumes the
    same way as in step 11.
13. Edit the copied project on the phone (trim something) and close the editor. With Copy to Mac on,
    expected: the "On your Mac" badge disappears within a few seconds (the Mac's copy is older), and
    copying again on the Mac offers "Copy again".
14. Tap Forget All Macs and confirm. Expected: the paired list empties; the Mac can no longer
    connect until it pairs again with a new code.
15. Settings › Privacy & Security › Local Network: turn simple-capture off, return and look at Copy to
    Mac. Expected: the status explains that the local network is off and where to turn it on.
    Turn it back on, return: the status reads Ready again.
16. Repeat steps 2-3 and 6-7 with the largest accessibility text size, in Dark Mode, with VoiceOver
    (the switch, status, each Mac, Pair a Mac and Forget All Macs all read sensibly), and on iPad in
    Split View. Expected: nothing clipped, every control reachable.
17. Over a USB cable with Wi-Fi off on both (expected to work, not promised): repeat step 10 and note
    the result.

Both ways (ADR-059, with the Mac app's "Copy with iPhone or iPad…" from desktop D6):

- B1. On the phone, export a project with destination Mac. Expected: "Saved … for your Mac"; the file is in Library › Exports. On the Mac, the device's Videos list shows it; Copy to Mac, then Save, gives the same video.
- B2. On the Mac, Send a video… to the phone. Expected: the phone's Copy to Mac status says it arrived; Library › Exports lists it; Save to Photos puts it in Photos and it plays; Share works.
- B3. Send the same video again. Expected: the Mac says it is already on your iPhone; Exports has no duplicate.
- B4. On the Mac, send a project to the phone. Expected: it appears in the phone's Library and opens, plays and exports. Send it again: already there. Edit it on the Mac and send again: a second copy appears; the first is unchanged.
- B5. Send a project that came from this phone back to it unchanged. Expected: "already here", no duplicate.

## Your Devices (ADR-061, desktop ADR-076)

- YD1. iPhone and iPad: on the iPad open Settings › Your Devices, turn it on, Show a Code. On the iPhone, Your Devices › Enter a Code and type it. Expected: both list each other as Nearby within a few seconds.
- YD2. On the iPhone open the iPad: its projects and videos are listed. Copy Here a project: it appears in the iPhone's Library and plays. Copy Here a video: it is in Exports.
- YD3. Send a Project… and Send a Video… from the iPhone to the iPad. Expected: they arrive (Library and Exports on the iPad); sending again says it was already there.
- YD4. Repeat YD2 from the iPad to the iPhone (the other direction, no new pairing).
- YD6. Type a wrong code three times. Expected: "The code didn't match…"; a fresh code then pairs.
- YD7. Mac: in the Mac app's Copy with Your Devices, Pair a Device shows a code (no QR); on the phone Enter a Code. Then copy both ways from the phone (the Mac must have "Let other devices copy with this Mac" on) and from the Mac.
- YD8. Forget All Devices on the iPhone. Expected: the list empties; the iPad can no longer open the iPhone until they pair again.
- YD9. Your Devices › Name: type "Studio iPad", Return. Expected: on another iPhone or iPad (and in the Mac's device search) it is found as "Studio iPad"; a device paired after the rename lists "Studio iPad". Clear the field: the name goes back to "iPad". A device paired before the rename keeps its old name until it pairs again (ADR-081).

## Pair keys and served progress (ADR-085, desktop ADR-091)

- PK1. Pair this iPhone with a Mac of the same build (Mac shows the code, phone types it), then copy a project each way. Expected: both copies work; the Mac's `link/peers.json` has a `key_id` for the phone (look, do not edit); the phone's row has no "Paired by an earlier version" line.
- PK2. PK1, then on the phone swipe the Mac's row › Forget while the Mac lists the phone's projects. Expected: the Mac's listing fails at once and Copy Here from the Mac fails until they pair again with a new code; pairing again works.
- PK3. iPhone and iPad both on this build: pair by a code, copy both ways, then Forget the iPad on the iPhone. Expected: the iPad can no longer open the iPhone; the iPhone's other devices keep working.
- PK4. A phone paired with a Mac by an earlier build (no `key_id`), then update only the phone. Expected: both directions keep working without pairing again; the Mac's row says "Paired by an earlier version of simple-capture: forgetting it here may not stop it reaching this iPhone…".
- PK5. PK4, then Forget that Mac on the phone (no other device paired the earlier way). Expected: the Mac can no longer reach the phone; devices paired with this build keep working; pairing the Mac again works.
- PK6. An iPhone of the earlier build and an iPad of this build: pair (either side shows the code) and copy both ways. Expected: it works as before (the earlier way, no `key_id` on either side).
- PK7. On the Mac, send a project of a few hundred MB to the phone with Your Devices open on the phone. Expected: the status shows "Receiving “<title>” from <Mac> · X of Y · About N minutes left" with a bar that fills; outside Your Devices the banner and the Dynamic Island show it; it goes when the project lands. Copy Here a phone project on the Mac: the phone shows "<Mac> is copying “<title>” · …" with its Library title. Record for This Mac shows no such row.
- PK8. Send a project from the phone to the Mac twice (the second after editing it): no long "Preparing" pause before bytes move (hashes come from the cache); both land.

## AirDrop and the share sheet (ADR-062)

- AD1. iPhone Library › a project › Share… › AirDrop › your Mac. Expected: the Mac receives one `.sc` item (not a folder of files); opening it adds it to the Mac Library.
- AD2. Mac (Finder or the app's Share…) › AirDrop a project to the iPhone. Expected: "Open in simple-capture"; it opens in the editor; doing it again says it is already in your Library.
- AD3. AirDrop a project iPhone → iPad, and Mac → Mac. Expected: as AD2.
- AD4. AirDrop an exported video from the Mac to the iPhone. Expected: it lands in Photos. Opening a video from Files with simple-capture puts it in Exports.
- AD5. Library › a project › Send to Device… with a paired iPad nearby. Expected: it is sent; the iPad shows "arrived" with the project in its Library. Send a video from Exports: the iPad's notice offers Save to Photos.
- AD6. In the Files app, On My iPhone › simple-capture: each project shows as one item; tapping it opens simple-capture.

## Review fixes (ADR-063)

- RF1. Start a screen recording from Control Center while an export is running in simple-capture. Expected: the export keeps going; when the recording is saved a notice offers Open / Later.
- RF2. Library while a screen recording runs: a "Recording 0:42 · Stop…" row; after stopping, "Saving your screen recording…".
- RF3. Copy Here a large project from a paired device, tap Back, let the screen sit. Expected: a progress notice stays at the top with Cancel; the screen does not lock; the copy finishes.
- RF4. Show a Code › Send Code with AirDrop… to your other device. Expected: it opens Your Devices there and pairs with no typing. Copy a code on the Mac, Enter a Code › Paste on the iPhone: pairs.
- RF5. Turn off Local Network for simple-capture in iOS Settings, open Your Devices: "can't see your other devices without Local Network access" with Open Settings.
- RF6. Library: search for part of a title (accents ignored); sort by Longest, Largest, Name.
- RF7. Touch and hold the app icon: Record Screen, Record Camera, Import, Your Devices each open the right screen.
- RF8. Export with Include Sound off: the video has no audio track. Settings › Countdown 3 s: Record shows 3, 2, 1 before the take; tapping Record during it cancels.
- RF9. Import › From Files a video in iCloud Drive: it becomes a project. Exports › a video › Edit as New Project: it becomes a project.
- RF13. First Record tap: iOS asks about notifications, then the broadcast sheet opens. Record, go to another app, stop from the red status indicator. Expected: "Screen recording saved · Tap to edit it in simple-capture"; tapping it opens the editor on the recording.
- RF11. Spotlight: swipe down on the Home Screen, type a project title. Expected: the project is listed with its poster; tapping it opens the editor.
- RF12. iPad with Files in Split View: drag a video onto the Library (it imports), drag a project card into Files (one `.sc` item), drag an Exports row into Mail.
- RF10. VoiceOver: starting, saving and exporting are announced; Exports rows read as buttons and open Quick Look.

## Control, Dynamic Island, Handoff (ADR-064)

- CH1. Control Center › + › add simple-capture's Record Screen. Tap it: simple-capture opens on Record with the system sheet up; Start Broadcast records. While recording, the control reads Stop Recording; tapping it opens the sheet with Stop Broadcast.
- CH2. iPhone with an Action button: Settings › Action Button › Controls › Record Screen. Press it: as CH1.
- CH3. Start a screen recording: the Dynamic Island shows a red dot and the time; long-press shows Stop, which opens the sheet. After stopping it reads "Screen recording saved" (or disappears when you open the app).
- CH4. Copy Here a large project from a paired device: the Dynamic Island shows the copy and its percent until it finishes.
- CH5. Open a project in the iPhone editor with the Mac nearby (same Apple ID, Handoff on): the Mac's Dock shows simple-capture's Handoff icon; clicking it opens the project on the Mac (copied over Your Devices if the Mac did not have it). Then the other way: open a project on the Mac, continue on the iPhone from the app switcher.
- CH6. Handoff from a device that is not paired: "Pair <device> in Your Devices to continue its projects here."
- CH7. Copy Here a large project from a paired device, then lock the phone mid-copy and wait two minutes. Expected: the Lock Screen activity reads "Paused. Open simple-capture to carry on." (a pause symbol in the compact Dynamic Island) instead of a frozen percent. Unlock and open the app: the activity updates again or ends with the copy.

## Camera takes (ADR-065, desktop ADR-080)

- CT1. A screen recording with no camera: Camera › Record Yourself, Front, Record. After 3-2-1 the video plays silently from the playhead; talk; Stop. Expected: a "Take 2" clip on the camera lane from the playhead; playing it shows you in the bubble with your voice.
- CT2. Move the playhead later, Record Another Camera Take, Back camera, record 5 s. Expected: "Take 3" from there; the back camera is shown where it plays.
- CT3. Record a take over part of an earlier take: the earlier one is cut there (no doubled voices).
- CT4. Split, trim, slide and delete take clips on the camera lane; Undo and Redo each step.
- CT5. With a take at the playhead, change the bubble's size and position: only that take's placement changes.
- CT6. "Play the video's sound" with headphones: you hear the video while recording; the take's microphone has only your voice.
- CT7. Export: each take appears and is heard only where its clips are. Copy the project to the Mac: the Mac shows the same takes.

## USB cameras on iPad (ADR-080)

- **UC1:** iPad with USB-C: plug in a USB webcam, open a project, Camera › Record Yourself. Expected: the Camera control is a menu with Front, Back and the webcam's name. Choose the webcam and record 5 s: the take shows the webcam's picture, mirrored like the front camera.
- **UC2:** with the webcam chosen in the take sheet, unplug it. Expected: the choice goes back to Front.
- **UC3:** Library › Add Yourself on a project without a camera, webcam plugged in. Expected: a Camera menu on the confirm page; recording with the webcam adds its picture and the microphone. Without a webcam the confirm page has no Camera row.

## Parity and device-link fixes (ADR-066)

- **PL1 Take thumbnails and waveforms:** in the editor, record two camera takes. Expected: each
  take's clips on the camera lane show its own pictures and, under them, its own microphone
  waveform; the main waveform and captions are unchanged by the takes.
- **PL2 Control Center mid-copy:** start copying a large project from the phone to the Mac (or
  the Mac pulling from the phone), then pull down Control Center and Notification Center and
  close them. Expected: the copy carries on.
- **PL3 Leave mid-copy:** start a copy and press Home. Expected: the copy keeps going for up to
  about 25 s; a longer one pauses and the Mac says the phone left simple-capture; open the app
  and try again: it carries on where it stopped.
- **PL4 Handoff from the phone while editing:** open a project the Mac doesn't have in the phone's
  editor; on the Mac, click the Handoff icon. Expected: the Mac copies it and opens it.
- **PL5 Pairing file from AirDrop:** AirDrop a pairing code to the phone and open it. Expected:
  "Pair with “name”?" with Pair and Cancel; Cancel pairs nothing.
- **PL6 Arrival notice:** send a video from the Mac, then (before dismissing the notice) open
  Your Devices on the Mac again. Expected: the "arrived in Exports" notice and Save to Photos stay
  until Dismiss.
- **PL7 Send to Device with sharing off:** turn off Let Other Devices Copy, open Send to Device,
  tap Turn On Your Devices. Expected: nearby devices appear without closing the sheet.
- **PL8 Screen awake:** export a long video while a copy finishes. Expected: the screen stays on
  until the export ends.
- **PL9 Restart and Discard:** during a camera take, tap … › Restart Take › Restart. Expected: a
  new take starts and the first is gone. Then … › Discard Take › Discard: the camera preview
  returns and nothing new is in the Library.
- **PL10 iPad keyboard:** in the editor with a keyboard, press ⌘L. Expected: the Library.
- **PL11 Countdown:** with a fresh install, record a camera take. Expected: a 3-2-1 countdown
  (Settings › Countdown › Off turns it off).

## Recently Deleted (ADR-067)

- **RD1:** delete a project. Expected: the dialog says it moves to Recently Deleted for 30 days;
  the Library ends with "Recently Deleted 1".
- **RD2:** open Recently Deleted, swipe the project, Restore. Expected: it is back in the Library
  and opens in the editor.
- **RD3:** delete two projects, Delete All, confirm. Expected: the row disappears and Settings ›
  Storage shows the space freed.
- **RD4:** the Files app (On My iPhone › simple-capture) doesn't show deleted projects.

## Library Select (ADR-082)

- **LS1:** Library with three projects › ⋯ › Select. Expected: the title reads "Select Projects", Record and Import give way to Share, Send to Device and Delete (disabled); tapping cards picks them with a green check and ring; the title counts them. VoiceOver reads "Selected" on picked cards.
- **LS2:** pick two, Share. Expected: the share sheet offers both projects (AirDrop to a Mac opens both).
- **LS3:** pick two, Send to Device, choose a nearby device. Expected: both arrive, one after the other.
- **LS4:** pick two, Delete. Expected: "Delete 2 Projects?"; Delete moves both to Recently Deleted and Select mode ends. Select All then Deselect All work; Done leaves Select mode.
- **LS5:** pick a take still being recorded with a finished project. Expected: Delete deletes only the finished one; Share skips the recording.

## Markers (ADR-068, desktop ADR-085)

- **MK1:** on the Mac, record with two Mark presses (⌥⇧M); copy the project to the iPad. Expected:
  two yellow flags on the ruler; `'` and `;` on a keyboard jump to them; VoiceOver's playhead
  offers Next Marker and Previous Marker.
- **MK2:** cut out the part with the first marker. Expected: its flag goes; the other moves with
  the edit.

## Hold a frame and voice-over (ADR-101, desktop ADR-105 to ADR-107)

**HV1 Hold**
1. Put the playhead in a moving part and tap Hold. Expected: a clip marked Held, 2 seconds long and
   selected; the picture stands still there without sound, then goes on where it stopped.
2. Drag its right edge, then change Length in Clip. Expected: only its length changes.

**HV2 Voice-over (on a device: the simulator has a synthetic microphone)**
1. Audio, Record Voice…, with the speaker on. Expected: only the microphone is asked for; the video plays
   without its sound while you talk; the voice lands where you started, on a lane of its own.
2. Say a word exactly when something happens in the picture and play it back. Expected: they match.
3. Again with AirPods. Expected: the same, with no more than a small delay.

**HV3 Editing a voice-over**
1. Drag it, trim both ends, split it at the playhead, delete a part, undo. Expected: trimming never moves
   what is said; the recording's own clips do not change.

**HV4 Even Loudness and Less Noise**
1. In a recording with quiet and loud speech and a fan, turn on each. Expected: "Listening…" for a moment
   the first time; the quiet part is as loud as the loud one; the fan is lower and the voice still sounds
   like you. Export: it sounds the same as the editor.

**HV5 With the Mac**
1. Copy the project to a Mac with 0.2.0. Expected: the same held frame, voice-over and switches. A Mac with
   0.1.1 opens it and leaves those parts of the project as they are.

## Markers, versions, frames and copies (ADR-104 to ADR-107)

**PO1 Markers and chapters**
1. Markers, Add at Playhead three times, at least 10 seconds apart, naming each. Copy Chapters, and paste into Notes.
   Expected: one line per marker with its time, starting at 0:00. The note about YouTube goes away.
2. With a keyboard: M adds a marker, ; and ' go between them.

**PO2 Save Frame**
1. Put the playhead somewhere and tap Save Frame. Expected: that picture, with captions, text and blur boxes in it. Save
   to Photos: it is in Photos at the project's full size.

**PO3 Exporting a part**
1. Mark In, Mark Out, Export. Expected: Whole Video is chosen. Choose the part: the estimate gets smaller, and the video
   has only that part, with its sound.

**PO4 Screen Above Camera**
1. In a project with a camera, Frame, 9:16, Screen Above Camera. Expected: the screen on top and the camera filling the
   rest; Screen height moves the line between them. Export: the same picture.

**PO5 Find Text to Hide (on a device)**
1. Record a screen that shows an email address for a few seconds, then Blur, Find Text to Hide…. Expected: it is listed;
   the eye shows where. Hide All, then play: it is covered for as long as it shows. One Undo takes all the boxes away.
2. Start it again on a long recording and close the panel. Expected: the editor works as before.

**PO6 Earlier versions and Duplicate**
1. Edit a project over more than ten minutes. Versions, Restore the first. Expected: the recording as it was made;
   Undo brings your edits back.
2. Library, touch and hold, Duplicate. Expected: a second project; changing it leaves the first as it was.

**PO7 Which copy is newer (two devices with this version)**
1. Copy a project to the Mac and change it there. Expected: Your Devices, the Mac: "Changed later than the copy in your
   Library". Change it here too: "This and the copy in your Library were each changed".
2. Open the project on the Mac and continue it here with Handoff. Expected: it opens, with "This project was changed later
   on" the Mac's name. Copy It Here: the Mac's version opens as a project of its own.
3. The same with a Mac on 0.1.1. Expected: copying works and nothing is said about which is newer.

## Pictures, music, transitions, joining and separate files (ADR-111, desktop ADR-121 to ADR-125)

**AX1 A picture**
1. Pictures, From Photos: choose an upright photo, then a PNG logo with a transparent background from Files. Expected:
   each is on the video at the playhead, upright, the logo without a box around it; no permission is asked for.
2. Drag it, pinch it, and turn it with its handle; change Opacity, Corners and Fade. Expected: it follows at once, and
   each drag is one Undo.
3. Drag its ends on the Pictures lane. Export. Expected: it shows exactly then, as in the preview.

**AX2 Music**
1. Audio, Add Music…: a song from Files, under a recording in which you speak. Expected: it is on the Music lane with its
   name, gets quieter just before you speak and comes back after, and fades out at the end.
2. A short loop, Repeat to the End. Expected: no click between the copies.

**AX3 Transitions and fades**
1. Split, delete a piece, select the clip after the cut, and try each transition at 0.5 and 2 seconds. Expected: the
   timeline doesn't move; playing it doesn't stall.
2. Fade in and out, then export. Expected: black and silent at the very start and end.

**AX4 Join**
1. Join: a recording with a camera, Everything, At the End. Expected: the video is longer, the second part has its own
   edits and camera, and Clip says which recording it is from. One Undo takes it out.
2. Only the Camera, then Only the Sound, of another one. Expected: they lie over the video, which keeps its length.

**AX5 Separate files**
1. Export, MP4, Separate Files, of a project with a camera, a voice-over and music, to iCloud Drive or a USB drive.
   Expected: one folder with Screen, Camera and a WAV for each sound, all of the same length. In another editor they
   match when each starts at 0.

**AX6 With the Mac**
1. Send a project with a picture, music, a transition and a joined recording to a Mac with 0.2.0 and back. Expected: the
   same on both. A Mac with 0.1.1 plays the joined recording as one long one, without the picture, the music and the
   transition, and leaves them in the project.

## Recording with the camera in clips (ADR-113)

The simulator's camera only pretends to zoom, focus and light, so all of this needs a real iPhone.

1. **RC1** Camera, Back: tap 0.5, 1, 2 (and 5 or 8 where the phone has it), then pinch slowly from wide to far. Expected:
   the numbers match the Camera app's, the picture changes lenses without going black, and also while recording.
2. **RC2** Tap a near and then a far thing. Expected: a yellow square; it gets sharp there and the brightness suits it.
   Drag the sun up and down. Expected: brighter, darker. Point the phone somewhere else: the square goes away.
3. **RC3** Touch and hold. Expected: "Locked"; walking around changes neither focus nor brightness until you tap Locked.
4. **RC4** The light with the back camera while recording. Expected: the flash stays lit, and goes out after Stop. With the
   front camera the screen turns bright with a white frame, and goes back to your brightness afterwards.
5. **RC5** Steady the Picture on Strong, record while walking and talking, Stop. Expected: much calmer than Off; the first
   word is there and lips match; the last second is there.
6. **RC6** Record a clip, pause, change places, line yourself up with the outline, record another. Expected: the outline
   fits what the preview shows, also with the front camera and in landscape; you hardly jump at the cut.
7. **RC7** Four clips: normal, 0.5×, 2× and 0.3×; delete the last one; Stop. Expected: three clips in the editor with those
   speeds; the slow one moves smoothly; sound keeps its pitch. Drag the end of the third clip to the right: the deleted
   clip is still in the recording.
8. **RC8** Length 15 Seconds. Expected: it pauses at 0:15 by itself and says so; the finished video is 15 seconds; deleting
   the last clip lets you go on. The next take starts with the same length.
9. **RC9** Both cameras: zoom, focus, light and two clips. Expected: both pictures stay in step; Strong is not offered.

## Crop, filters, speed, green screen, movement, stickers and cover (ADR-114)

Playing should not stall on any of these. Look at each once in the export too.

1. **EE1** A clip: Crop and Turn by dragging the corners, a shape, Turn, Mirror and Straighten; the same for the camera and
   a picture. Expected: a clip's panel opens at full height with Undo beside Done; each drag is one Undo; blur boxes and
   drawings stay on what they mark.
2. **EE2** Filters and Colour: each filter, its strength, each slider, Use on All Clips. Expected: it follows your finger.
3. **EE3** Play Backwards, then a Speed Curve with your own points. Expected: picture and sound together, your voice at its
   own pitch along the curve.
4. **EE4** Green Screen on the camera, What Is Behind the Person: Blur, Colour and Picture. Expected: you stay whole, hair
   included; it plays without stalling and the export is finer than the preview. Then a coloured wall with its colour
   taken from the picture.
5. **EE5** A video from Photos over the video. Expected: upright, with its sound; crop, speed, split and trim keep both
   together.
6. **EE6** A sticker and an emoji with a ready-made move; a keyframe of your own on a text. Expected: it moves as in the
   preview; dots on its bar.
7. **EE7** Each voice effect on your speech; Sound Effects: listen, then add. Expected: heard at once; added at the
   playhead.
8. **EE8** Each caption look, playing. Expected: the word being said stands out in time.
9. **EE9** Export with a cover to Photos and to Files, with the cover as a picture too. Expected: Files shows it as the
   video's picture; the JPEG can be picked as the cover in TikTok, Instagram and YouTube.

## Text to speech (ADR-116)

1. **TS1** Audio, Add Text to Speech…: type three sentences, Listen. Expected: each plays, the line under Listen says which;
   Stop stops at once; the next follows without a long wait, also on an older iPhone.
2. **TS2** Other voices, 0.8× and 1.4×. Expected: they differ clearly, and stay understandable at their own pitch.
3. **TS3** A name or a made-up word: tap it under the text and type how it sounds; Listen. Expected: it is said that way.
4. **TS4** Turn on Make Captions from the Text, Add. Expected: a bar for each sentence under Voice and a caption for each, in
   step with the voice; the app can be used while it is made, and Stop ends it.
5. **TS5** Tap a bar, tap a word, move the playhead to where something happens, Say “…” at Playhead. Expected: the word is
   heard exactly there.
6. **TS6** Move the playhead a little past or before the end of a sentence, End at Playhead. Expected: it ends there, slightly
   faster or slower, at the same pitch.
7. **TS7** Three markers, then new speech with Start Each Sentence at a Marker. Expected: each starts at its marker.
8. **TS8** Change Text or Voice…, change one sentence. Expected: the others keep their places; the captions follow.
9. **TS9** Listen, then go to the Home Screen, take a call, or connect headphones. Expected: it stops in the background; the
   sheet has your text when you come back.
10. **TS10** Copy the project to a Mac and back. Expected: it sounds the same, and its text can be changed on both.

## Script (ADR-102)

**TP1 Reading to the camera**
1. Record, Camera, Front, tap the speech bubble, write a paragraph, Done, Record. Expected: it scrolls from
   the start of the take, at a pace you can read aloud; your eyes look at the camera in the recording, and the
   text is not in it. Pause: it stops. A tap stops it, a drag moves it, and it goes on from there.

**TP2 Landscape, and on an iPad**
1. The same with the device turned. Expected: script, buttons and camera bubble don't cover each other.

**TP3 In the editor**
1. Camera, Record Camera Take…, and Audio, Record Voice…: turn Script on in each. Expected: the same script,
   scrolling while you record.

## Trial of iOS 27 screen recording (ADR-103)

**SK1 (owner)**
1. In `app/project.yml`, add `- screen-capture` under `UIBackgroundModes`. Don't commit it.
2. Connect an iPhone with iOS 27 and run `CONFIG=Debug just device`. Open Settings › Lab, turn quick mode off,
   and run Screen (iOS 27). Choose the whole screen with the microphone on.
3. For two minutes, use other apps, turn the phone, play a video with sound, lock and unlock it once.
   Expected: PASS. Share the file from Files › simple-capture › Lab either way: its numbers decide whether
   screen recording moves over.

## Remote (ADR-069, desktop ADR-085)

- **RM1:** on the phone, Your Devices › your Mac › Remote. Expected: "Not recording", the Mac's
  source name, Record enabled.
- **RM2:** tap Record. Expected: the Mac counts down and records; the phone shows "Starting in
  3…", then "Recording" with a ticking timer within a second of the Mac.
- **RM3:** Pause, Resume, Mark (and touch-and-hold Mark for a labelled one), Show/Hide Camera.
  Expected: each happens on the Mac; the editor shows the markers as flags.
- **RM4:** press Stop on the Mac itself, then Record on the phone. Expected: "The recorder changed
  on …" and the current state, not a second recording.
- **RM5:** quit the Mac app. Expected: "Can't reach …", and it reconnects when the app opens.
- **RM6:** Notes: type, leave, come back. Expected: the text is still there; the Mac never sees it.

## Record for This Mac (ADR-071, desktop ADR-086)

Needs the Mac app with desktop D8 and D9 (choosing the phone in the Camera and Microphone menus).

- **RC1:** on the phone, Your Devices › your Mac › Record for This Mac, Mic for Mac on, Start.
  Expected: the Mac's Microphone menu lists "<iPhone> (simple-capture)"; the phone reads "Choose
  <iPhone> in the Mac's Camera or Microphone menu", then "Connected to <Mac>" once it is chosen.
- **RC2:** press Record on the Mac. Expected: "Ready" during the countdown, then "● Recording 00:01
  for <Mac>" ticking with the Mac's timer; Pause and Resume on the Mac show "Paused" and back.
- **RC3:** lock the phone for a minute while recording, unlock, then Stop on the Mac. Expected:
  recording went on while locked; "Sending to <Mac> NN%", then "Done"; the Mac's editor has the
  phone's sound in step with the screen (clap on camera: within a frame).
- **RC4:** Camera for Mac, Back. Expected: a preview to frame with; Dim Screen darkens it and a
  tap brings it back; the recording's camera is the phone's, following cuts; with Mic for
  Mac on too, the phone's own sound is in the project but muted.
- **RC5:** while recording in Camera mode, go to the Home Screen. Expected: the phone's part ends
  ("The camera stopped when simple-capture left the screen"); the Mac still merges what was
  recorded.
- **RC6:** while recording in Mic mode, receive a phone call. Expected: "A call stopped the
  recording", and what was recorded before the call merges.
- **RC7:** while recording, turn Wi-Fi off on the Mac for a minute, then on. Expected: the Mac's
  chip turns amber and back; the phone keeps recording; the merge is in step.
- **RC8:** quit the Mac app while recording and leave it closed for 10 minutes. Expected: the
  phone stops ("There was no word from the Mac for 10 minutes…") and lists the recording under
  Not Yet Collected; the Mac collects it when it opens again.
- **RC9:** with a second Mac, choose the same phone while the first records. Expected: the second
  Mac is refused; the first carries on.
- **RC10:** Not Yet Collected: delete a recording. Expected: it asks first, then it is gone.
  A collected recording disappears from the phone 7 days after the Mac took it.
- **RC11:** a 60-minute Mic recording with the phone locked. Expected: no drift at the end (clap
  in step within a frame); it collects in reasonable time.

## The phone's picture in the Mac's preview (ADR-073, desktop ADR-088)

- **PV1:** Record for This Mac › Camera for Mac (front, then back). On the Mac choose the phone as
  the camera. Expected: the Mac's preview shows the bubble with the phone's live picture
  (a few frames a second), the right way round, same look as a Mac camera.
- **PV2:** drag and resize the bubble on the Mac before recording; record and stop. Expected: the
  merged camera sits where the bubble was.
- **PV3:** turn the phone's Wi-Fi off for a moment. Expected: the Mac shows the placeholder with
  "No picture", and the picture returns when the link does.

## Send Back, copies after locking, new recordings (ADR-089 to ADR-091)

Two paired devices with this version; the Mac steps need simple-capture 0.2.0.

- **SB1:** on the phone, copy a project from the Mac, edit it, then Send to Device… › Send Back to
  <Mac>. Expected: the Mac's project has the edits under the same name, its earlier version is in
  the Trash, and the phone says so. Edit and send back again: it works again.
- **SB2:** edit the original on the Mac, then send back from the phone. Expected: both are kept and
  the phone says the original there is not the version you copied.
- **SB3:** open the original in the Mac's editor, then send back. Expected: the phone says
  <Mac> can't replace the original now because it is open there. Nothing is changed on the Mac.
- **SB4:** on the Mac, put the replaced version back from the Trash and open the Library. Expected:
  both are there, and copying either to the phone brings the one you chose.
- **SC1:** send a project of 1 GB or more to the Mac and lock the phone at once. Expected: iOS shows
  the copy on the Lock Screen with its progress, only once, and the project arrives with the phone
  still locked.
- **SC2:** the same with the phone's Home Screen instead of locking, then with several selected
  projects. Expected: one system progress for all of them, and all arrive.
- **SC3:** press Stop on the system's progress. Expected: the copy ends, simple-capture says it was
  stopped, and sending again carries on where it was.
- **SC4:** start the copy on the Mac instead and lock the phone. Expected: as before, it goes on for a
  few seconds, stops, and resumes when simple-capture is opened.
- **SC5:** Your Devices › New Recordings › Send To › <Mac>. Record with the camera, Stop. Expected:
  the take opens in the editor and arrives on the Mac without a tap. Repeat with a screen recording.
- **SC6:** quit simple-capture on the Mac, record twice on the phone. Expected: Your Devices says 2
  recordings wait. Open the Mac app and leave Your Devices on the phone: both arrive.
- **SC7:** delete a waiting recording, and set Send To to Off with one waiting. Expected: neither is
  sent; the second stays in the Library.
- **SC8:** record several minutes, and while it is being sent by itself choose Off, then try again with
  Forget This Device. Expected: the copy stops at once and nothing arrives on the Mac.
- **SC9:** while a new recording is being sent by itself, lock the phone. Expected: no system progress
  on the Lock Screen; the copy stops and goes on when simple-capture is opened.

## App Review fixes (ADR-092)

Delete the app first so that iOS asks again.

- **AR1:** Record › Camera, Continue, Don't Allow. Expected: "Camera access is off". Record the
  Screen Instead opens screen recording, and Record opens on it the next time too.
- **AR2:** allow the camera, refuse the microphone. Expected: the camera records without sound.
- **AR3:** with the microphone off, Add Yourself and Camera › Record Camera… Expected: both record,
  and both say there is no sound.
- **AR4:** delete the app and pair again; Record for This Mac with only Camera for Mac on. Expected:
  no microphone prompt and no orange dot, only the camera's green one. The Mac's recording has the
  phone's picture and no phone sound.
- **AR5:** Screen + Camera on an iPad that keeps the camera live, microphone never asked for.
  Expected: only the camera prompt appears before the Screen Broadcast sheet.
- **AR6:** as AR5, then stop the recording from Control Center while another app is in front.
  Expected: the green camera dot goes out within a few seconds, without opening simple-capture.
- **AR7:** turn on Record for This Mac with the camera, then close its screen. Expected: the green dot
  goes out and the Mac says the phone is not available. Again, but close it while the Mac records:
  "Recording for <Mac>" with Stop stays on top of every screen, and Stop ends the take.
- **KT1:** Camera › Record Camera…, and during the take swipe simple-capture away in the app switcher. Open
  the project again. Expected: "A camera take recorded at … isn’t in the video yet." Add to Video puts it
  where it was recorded, with at most the last second missing.
- **KT2:** the same with Add Yourself. Expected: "A recording of you isn’t in the video yet"; Add to
  Video adds the bubble where it was placed, and the editor comes back with it.
- **KT3:** a phone call during a camera take. Expected: the take ends and is added up to the call.
- **AR8:** Record › Camera with a countdown, and go to the Home Screen during it. Expected: back in
  the app nothing starts by itself.

## Captions (M10)

Device: an iPhone or iPad on iOS 26 or later, debug or release build, no `SC_CAPTIONS_FAKE`.
Use a take of about two minutes with clear speech on the microphone.

**CAP-1 Model download only on request**
1. Settings → General → Language & Region: note the device language. Open the take, tap Captions.
   Expected: the panel says recognition runs on this device; the language picker shows the
   device's language (or US English) and marks languages already "on this device".
2. Pick a language whose model is not on the device. Expected: "The speech model for … isn't on
   this device yet" and a **Download from Apple** button; **Generate Captions** is dimmed. Nothing
   downloads until you tap the button.
3. Tap **Download from Apple**. Expected: a progress bar with a percentage; when done, the
   language shows "(on this device)" and Generate is enabled.

**CAP-2 Permission (M10.2)**
1. On a fresh install, tap **Generate Captions**.
   Expected (the plan's assumption): no speech-recognition permission alert appears and the app
   keeps running. If an alert appears, or the app quits, write down exactly what happened: the
   usage string must then be added (see the ADR "No speech-recognition usage string").

**CAP-3 Generate**
1. Tap **Generate Captions**. Expected: "Reading the sound…", then "Recognizing speech on this
   device…", then "Placing captions…"; then "Made N captions." and caption items on the text
   lane, near the bottom of the preview, words appearing as they are spoken.
2. Turn on Airplane Mode and repeat on another take. Expected: captions are still made (audio
   never leaves the device).
3. Play the take. Expected: each caption shows while its words are said; none overlap.

**CAP-4 One undo step**
1. After CAP-3 tap **Undo** once. Expected: every caption disappears at once.
2. Tap **Redo**. Expected: they all come back.

**CAP-5 Fix a word and restyle**
1. Select a caption on the text lane and change a word with the Text tool. Change its font size
   or colour. Expected: the change shows in the preview; the Captions panel still counts it.
2. Copy the project to the Mac over the device link. Expected: the edited caption keeps
   its text, style and caption marker.

**CAP-6 Regenerate after a cut**
1. Cut out a stretch of speech in the middle and reorder two clips. Open Captions.
   Expected: "You changed the clips since these captions were made." and a **Regenerate** button.
2. Tap **Regenerate**. Expected: quick (no "Recognizing speech" step); captions now follow the cut
   and the new order; the notice goes away. Manual word fixes from CAP-5 are replaced.

**CAP-7 Remove**
1. Tap **Remove Captions**. Expected: "Removed N captions."; every caption gone, other text items
   stay. Undo once brings all of them back.

**CAP-7b Vertical video (desktop ADR-104)**
1. With captions nobody has changed, Frame → 9:16. Expected: short lines a little above the lower third
   and slightly left of the middle; one Undo brings back the old frame and lines.
2. Move one caption, then change the frame. Expected: that one stays where you put it.
3. Export for TikTok, Reels & Shorts and look at it as a draft in each app. Expected: no caption is
   under a button or the description.

**CAP-8 Export and the Mac (★ Gate M10)**
1. Generate captions, fix a word, cut a clip, Regenerate, export. Expected: the exported video
   shows the captions.
2. Copy the project to the Mac and open it. Expected: the same captions, editable as text.

**CAP-9 Accessibility and layout**
1. Largest Dynamic Type size, VoiceOver on, light and dark, iPad split view and iPhone in landscape.
   Expected: every button is reachable and spoken ("Download from Apple", "Generate Captions",
   "Regenerate", "Remove Captions", the language picker); no text is clipped.

**CAP-10 New recordings (ADR-097)**
1. Settings → Caption new recordings → your language. If it says "download from Apple", expected: a
   progress bar, and the language is chosen when it is done.
2. Record the screen for a minute while speaking, then open simple-capture. Expected: "Making captions…"
   under the preview, then "Made N captions."; one Undo removes them all.
3. Edit, scroll the timeline and play while it says "Making captions…". Expected: nothing stutters.

**CAP-11 Camera right after**
1. Screen + Camera without the live camera, with the microphone off for the screen. Speak while recording
   yourself. Expected: captions come after the camera is added, from what you said there.
2. With New Recordings going to a Mac as well: the copy on the Mac has the captions.

**CAP-12 Leaving the app**
1. Start a long recording's captions, then go to the Home Screen for a minute and come back. Expected:
   they are made. Again, but close the app in the app switcher: they are made after the next launch.

## iCloud (ADR-098)

IC1 works in a debug build with `-scCloud off` as a launch argument, which puts a folder in iCloud's
place. IC2 to IC5 need the app signed for the container (the desktop repo's `docs/RELEASING.md`,
"Turning on iCloud"), and a Mac and this device on the same Apple Account.

**IC1 Turning it on**
1. Library, touch and hold a project, Copy to iCloud. Expected: it says what is copied and where, and
   nothing is copied yet. Turn On: the project is copied and listed. Remove: it goes.

**IC2 To the Mac**
1. Copy a project, lock the phone, and open iCloud… in the Mac's Library on another network. Expected:
   the project appears with this device's name; Copy Here downloads it, and it opens and plays.

**IC3 From the Mac**
1. Copy a recording to iCloud on the Mac. Here: Library › ⋯ › iCloud. Expected: it is listed with the
   Mac's name. Copy Here, and leave the app for a minute while it downloads. Expected: it goes on when
   you come back, lands once, and is gone from the list on both.

**IC4 No iCloud**
1. Sign out of iCloud, or turn iCloud Drive off. Expected: iCloud says so and offers no copies; the rest
   of the app works.

**IC5 A full iCloud**
1. With less free iCloud space than a project needs, copy it. Expected: the list says that iCloud is full;
   the project is still in the Library.
