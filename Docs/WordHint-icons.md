# Wisp icons and hint strip

<img src="../InputMethod/Icons/WordHint.png" width="128" alt="A flowing mint w on a dark teal tile">

Wisp uses the **Mint** palette (01 · 薄荷青). The [app icon](../InputMethod/Icons/WordHint.png) has a single rising stroke. The [menu template](../InputMethod/Icons/WordHintTemplate.svg) has thicker joins and a transparent background so macOS can tint it on light and dark menu bars.

![Wisp menu icon on light and dark backgrounds at 2×](WordHint-menu-preview.png)

## At the caret

![Idle and expanded strips with history off and on](Wisp-Flow/Spacing.png)

The idle strip is 50 × 26 pt. The icon and history dot stay in place as Tab reveals hints. Near the right edge of the screen, the text can open to the left. Waiting, word suggestions, pinyin and single-line notices share the same height. Only the list of grammar edits expands vertically.

## Building the icons

Run `make ime` on macOS. The build uses the checked-in app PNG to make an ICNS and the [monochrome PNG](../InputMethod/Icons/WordHintTemplate.png) to make an 18 pt TIFF with 18 and 36 px representations. The menu preview above uses the built TIFF.

See the [artwork and palette studies](Wisp-Flow/README.md) for the source paths, icon prompt and alternative colors.
