## ADR-XXX: What the full accessibility audit fails on, and Reduce Motion

- **Status:** Accepted (layer 3, stream m8; fills in M8.4).
- **Context:** M8.4 asks for a UI test that runs `performAccessibilityAudit()` on every screen.
  Run with every audit type, the audit also reports things the app does not draw or style:
  the user's video behind the editor and Record previews, the system's Liquid Glass bar buttons
  in sheet navigation bars, Form section footers and standard Picker/Toggle rows, and Apple's
  secondary label colour ("Contrast nearly passed": 3:1 but not 4.5:1 for small text). The
  editor's bars (top bar, tool strip, timeline controls) cap their text size and show the Large
  Content Viewer instead, which the audit reports as "Dynamic Type partially unsupported".
- **Evidence:** app/UITests/AccessibilityAuditUITests.swift prints every issue, excused or not
  (build logs `audit <screen>: …`). The audit found and this stream fixed: the editor's duration
  under the title (secondary on the bar; now primary and folded into the title button's
  accessibility value), the timeline summary, Snap, the tool strip's translucent bar (now opaque),
  the preview's blur-box bar (material over video; now an opaque capsule, chosen look filled),
  the Import sheet's descriptions (secondary on the card fill), the Record elapsed time and the
  Frame panel background summary ("may be clipped").
- **Decision:** One audit test per screen (Library, empty Library, Record ready, Export, Import,
  Settings, Add Yourself confirm) and one walking the editor and every tool panel, on iPhone
  (sheets) and iPad (inspector). Every issue fails except: the two previews; controls over the
  editor's picture for contrast; listed system-drawn elements (sheet bar buttons, two Form
  footers, three standard Settings rows and their picker values); unattributable issues (no
  identifier and no label); Dynamic Type in the bars that show the Large Content Viewer; and
  "Contrast nearly passed". Each exception is named in the test with its reason. Reduce Motion:
  the app's own animations (Record bubble snap, microphone meter, play/pause symbol change)
  go through `Motion`, which drops them when `accessibilityReduceMotion` is on; the timeline's
  fling already stops without deceleration. System sheet and navigation transitions follow the
  setting themselves; there are no auto-playing previews.
- **Alternatives:** Running only `.dynamicType`, `.hitRegion` and `.sufficientElementDescription`
  (what the M2/M5 tests did): misses contrast and clipping, which found real problems. Custom
  colours for every hint to beat 4.5:1: departs from the system look; Increase Contrast already
  raises it.
- **Consequences:** A new screen adds one audit test; a new exception needs a reason in the
  test. The M5 panel audit also accepts the capped bars, so it passes on iPad where the tool
  strip is beside the inspector.
