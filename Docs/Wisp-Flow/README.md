# Wisp artwork

![Wisp shown as a macOS app icon, in two menu bars and in a word hint](Preview.png)

Wisp ships with **01 · 薄荷青 (Mint)**. The lowercase **w** follows one curve. Its second rise extends a little higher, like a pen lifting off the page. The small monochrome version has a taller profile and thicker joins to stay legible at 18 pt.

| Artwork | Source | macOS asset |
| --- | --- | --- |
| App icon | [RGBA PNG](WordHint.png) | [ICNS](macOS/WordHint.icns) |
| Menu bar and word hints | [SVG](WordHintTemplate.svg) · [Transparent PNG](WordHintTemplate.png) | [18 and 36 px TIFF](macOS/WordHintTemplate.tiff) |
| Standalone mark for dark backgrounds | [Gradient SVG](Wisp.svg) | |

## Hint strip

![The compact and expanded strip with draft history off and on](Spacing.png)

The strip is 30 pt high with 8 pt between the icon, status dot, divider and visible text. Both ends use the same 8 pt inset. The icon and dot stay aligned with the caret through waiting, results and dismissal.

The menu bars are simulated. The strips are AppKit renders of [the actual panel](../../InputMethod/Panel.swift) using sample words. The build uses the files in [InputMethod/Icons](../../InputMethod/Icons).

## Color studies

[Light background](Colors/Preview.png) · [Dark background](Colors/Preview-dark.png) · [Mint × Cyan](Colors/Mint-Cyan.png)

These previews record the original color comparison before the strip was made more compact. The [palette data](Colors/Palettes.json) includes approximate gradient stops sampled from the Mint artwork. The other nine studies have [editable SVGs](Colors/Icons). They are design references. Wisp uses the first palette throughout.

## Artwork sources

The two SVGs use hand-drawn Bézier paths. The template PNG was rendered from the monochrome SVG. The ICNS and TIFF use the project's Makefile recipes in an isolated build directory.

The app PNG was made with the built-in ImageGen tool using the [previous Wisp app icon](https://github.com/Maxyann/Wisp/blob/5d8f43de6496ef74da4dcd220f5bf0962918d925/InputMethod/Icons/WordHint.png) as a reference.

<details>
<summary>App icon prompt</summary>

```text
Use case: logo-brand. Design a single exquisite, very minimal macOS icon for Wisp. The name evokes a little breath of air. Image 1 is an earlier version for the outer macOS tile geometry and mint / ink color family only. Completely REMOVE its inner rounded rectangle. Rethink the typography from scratch.
Just two elements total: the clean dark teal squircle and ONE large airy mint lowercase "w" directly on it. No inner container. Make the letter itself a striking original wordmark. It is drawn in a single supple, wide, continuous ribbon gesture, sweeping in from a soft rounded left tip, dipping and bouncing fluidly through two rounded valleys and a shorter middle crest, then gliding upward and out to the right in an elegant extended upstroke with a soft tapered, lifted tip. Like a w drawn by the wind. Strong unmistakable w silhouette with a light forward slant, buoyant asymmetric rhythm and generous open negative spaces between the strokes. Beautifully controlled contemporary Swiss/Japanese logo design, very reduced, no sharp zigzag. Aim for a hand-designed glyph full of quiet motion rather than a typeset font. The flowing lowercase "w" fills about 72% of the tile width and 54% of its height, optically centered.
Colors: matte ink-dark petrol teal tile, softly graded. The silky broad flat w has a delicate color transition from calm seafoam turquoise on the left to luminous pale mint on its rising right tip. A restrained tonal shift where the ribbon turns, very subtle and graphic. Very clean edges with minimal depth, graphic design rather than 3D rendering. Calm, fresh, soft, lively, distilled to a single gesture. Nothing else. No sparkle, no eyes, no face, no symbols, no dots, no keycap, no tails below the letter, no extra lines, no outlines, no glass, no plastic tubing, no bevels, no glow, no ornament, no additional text.
Single front-on square RGBA PNG, preserve the reference's upright rounded macOS outer tile with continuous corners and even transparent margin on all four sides. No backdrop, no mockup or multiple options.
```

</details>
