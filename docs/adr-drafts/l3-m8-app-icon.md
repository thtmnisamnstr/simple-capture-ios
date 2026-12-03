## ADR-XXX: The iOS app icon is the desktop glyph redrawn full-bleed, with dark and tinted variants

- **Status:** Accepted (layer 3, stream m8; M8.6).
- **Context:** M8.6 asks for the icon from the desktop artwork (engine/app/icons/source.png).
  That artwork is a macOS icon: a rounded green square with a transparent margin and corners.
  iOS masks the icon itself and App Store Connect rejects icons with an alpha channel. iOS 18+
  also shows dark and tinted icons.
- **Evidence:** source.png is 1024×1024 RGBA; the rounded square spans pixels 100–924 with a
  diagonal green gradient (about #257A59 top left to #0D4B34 bottom right); the glyph (white
  brackets and S, red dot) has R = 255 throughout. The previous AppIcon-1024.png was a copy of
  source.png, alpha included.
- **Decision:** The square is scaled to fill the 1024 canvas; the gradient is fitted as a plane
  per channel over background pixels and the glyph is separated by its red channel
  (alpha = (R − bg)/(255 − bg)), then redrawn opaque on: the fitted gradient (any appearance),
  a near-black green gradient (dark), and black with the glyph in grey levels and the dot at 67%
  grey (tinted). All three are opaque 1024×1024 PNGs in AppIcon.appiconset with the standard
  `luminosity` appearances. The generator is a one-off CoreGraphics script (kept out of the repo;
  the method is above, so the icon can be regenerated if the desktop artwork changes). The
  launch screen stays `UILaunchScreen` with no keys: a plain system-background screen in light
  and dark, no logo. The display name stays `simple-capture` (`CFBundleDisplayName`).
- **Alternatives:** Cropping inside the rounded square (glyph about 60% of the icon, larger than
  the desktop's proportions); flattening the macOS icon onto a colour (iOS would mask an icon that
  already has its own rounded corners and margin).
- **Consequences:** The home-screen icon matches the Mac's glyph and colours without a
  double-rounded look. The integrator may move the generator into scripts/ if it should live in
  the repo (needs no new dependency: Swift and CoreGraphics only).
