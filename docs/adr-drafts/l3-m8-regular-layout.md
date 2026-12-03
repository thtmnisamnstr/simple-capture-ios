## ADR-XXX: Editor layout rules for any window size

- **Status:** Accepted (layer 3, stream m8; fills in M8.1 and M8.3).
- **Context:** D.8 gives the regular-width editor an inspector column and a tall timeline
  with every lane, and the compact editor tool sheets "with a small detent so the preview stays
  visible". On an iPhone the 300-point detent covered the whole timeline (the Camera tool hid the
  camera lane it works on); on an iPad the inspector was a fixed 340 points and the tall
  timeline could take most of a short window at large text sizes.
- **Evidence:** Screenshots before the change (iPhone 18 Pro with the Camera sheet: lanes under
  the sheet; iPad Pro 11 editor) and after; desktop editor keeps the inspector at a fixed share
  of the window and the timeline at the bottom (engine/ui/src/routes/Editor.svelte).
- **Decision:** `EditorLayout` (EditorScreen.swift) holds three unit-tested rules.
  (1) Compact width with a tool sheet: the editor's column rises by the part of it the sheet
  covers, never more than at the sheet's smallest detent; the tool strip (which the sheet
  covers anyway) is left out meanwhile, so preview, transport and the timeline lanes of the
  tool stay visible above the sheet. It never rises by more than the preview can give up above
  its 120-point minimum (measured top bar, transport and timeline heights): at the largest text
  sizes the sheet then covers the lower lanes instead of pushing the top bar under the status
  bar, which the first version did. Not in a compact-height window (iPhone landscape), where
  nothing would be left. (2) The inspector is 34% of the editor's width within 320–440 points
  (45% within 360–560 at accessibility text sizes). (3) The tall all-lanes timeline is used
  when it needs at most 45% of the editor's height; otherwise the regular layout uses the
  compact lane set (the lanes of the selection and the open tool). The inspector header shows
  the tool's name as a heading and a "Tools" menu; the panel scrolls; there is no Done button.
  (4) A short window (vertical size class compact: any iPhone in landscape, including an
  iPhone Pro Max, which is regular width there) drops the timeline's zoom/snap row (pinch zooms;
  ⌘=, ⌘- and N from a keyboard) and lets the preview shrink to 60 points (compact) or the
  preview row to 112 points (regular), so the top bar, transport, timeline and strip all fit in
  about 400 points; before this the top bar was pushed off the screen (seen on iPhone 18 Pro
  Max landscape with the Text tool open). Tool sheets in a short window cover the editor, as
  the system presents them at full height there.
- **Alternatives:** A smaller detent (panels show too little); a vertical scroll view around
  the tall timeline (fights the timeline's own pan and drag gestures); switching on device type
  (D.8 forbids it).
- **Consequences:** `-scTool <tool>` (debug launch argument) opens a tool on launch for
  screenshots. UI tests close a tool with Done only when the sheet has one.
