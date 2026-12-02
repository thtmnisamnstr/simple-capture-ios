## ADR-XXX: A picked background picture is redrawn as an upright PNG or JPEG

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.2 ("image chosen
  with the photo picker and stored through `background_image`").
- **Context:** `background_image` takes a PNG or JPEG path of at most 64 MB and copies it into
  the project's `assets/` (docs/FFI.md). The photo picker hands over HEIC, JPEGs that rely on an
  EXIF orientation, and 48-megapixel images; the Mac app must show the same picture.
- **Evidence:** `FrameEditsTests.pictureBecomesAnUprightJpegOrPng` (a rotated JPEG comes out
  upright with its sides swapped; TIFF becomes JPEG; alpha becomes PNG; 5000 px becomes 4096 px)
  and the engine test that stores one through `background_image` and sets it.
- **Decision:** `PhotosPicker(matching: .images)` loads the item as `Data`;
  `BackgroundImageFile.write` redraws it with ImageIO (orientation applied, long side at most
  4096 px) into the app's tmp folder as PNG when it has transparency, else JPEG at quality 0.9;
  the session stores it with `background_image`; the panel sets it with `set_canvas`; the temp
  file is deleted. No Photos permission is needed (the picker runs out of process).
- **Alternatives:** Passing the original file (HEIC fails in Rust; EXIF orientation may be
  ignored; huge files waste memory); a fixed JPEG for everything (loses transparency).
- **Consequences:** A background picture is at most 4096 px on its long side, more than any
  canvas short side (2160) needs.
