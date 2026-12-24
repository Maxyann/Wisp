# Wisp icon artwork

<img src="../InputMethod/Icons/WordHint.png" width="128" alt="Wisp app icon with a dark w on a mint key">

The [app icon](../InputMethod/Icons/WordHint.png) and the project README use the full-color artwork. The [menu template](../InputMethod/Icons/WordHintTemplate.png) uses a transparent **w** cutout so macOS can tint the key for light and dark menu bars.

![Wisp menu icon on light and dark backgrounds at 2×](WordHint-menu-preview.png)

Run `make ime` on macOS to build the ICNS and the two-resolution TIFF. The menu image is 18 points square. Its 18 and 36 pixel versions include transparent padding, leaving about 13.5 points of visible height. The preview above was rendered from the built TIFF.

## Artwork sources

Both PNGs were edited with the built-in ImageGen tool using the corresponding [previous Wisp icons](https://github.com/Maxyann/Wisp/tree/3cdeff28cc2d20a95f798e97711fdce70341276a/InputMethod/Icons) as references. Building Wisp uses the checked-in PNGs and requires no image generation.

<details>
<summary>Application icon prompt</summary>

```text
Precisely edit this existing Wisp macOS app icon. Keep its exact dark midnight-teal continuous-corner square tile, subtle satin material, beautiful pale mint to turquoise gradient, gentle contact shading, lighting direction and transparent outside margins. Change the inner symbol only. Remove the little tail on the lower-left of the mint speech bubble COMPLETELY so the mint shape is now a perfectly smooth, symmetric horizontal rounded rectangle, like a rounded key, with an uninterrupted straight flat bottom edge between two identical round lower corners. No tip or protrusion anywhere. Enlarge this mint rounded rectangle to occupy about 79 percent of the dark tile width and 59 percent of its height. Keep the original chunky zigzag lowercase w with softly rounded terminals and joins, enlarge it slightly to 73 percent of the mint shape’s width and 58 percent of its height, dark navy inset on mint. Align the centers of the tile, mint rounded rectangle and w precisely. The w should remain completely recognizable and match the reference. Maintain the same polished macOS style. Front-on, square 1:1 RGBA PNG app icon. Preserve the transparent background around the tile. No additional text, no tail, no speech pointer, no outlines or decorations, no scene or mockup.
```

</details>

<details>
<summary>Menu template prompt</summary>

```text
Edit the supplied Wisp menu bar template icon. It is a pure black silhouette on transparent alpha with a chunky rounded lowercase w cut through the middle. Make ONLY these changes: remove the little pointed tail at the lower left entirely, replacing its edge with a smooth rounded corner that perfectly mirrors the lower right. Enlarge the entire icon and its w so the black shape almost touches the left and right edges of the square canvas with a tiny even 1% margin on both sides. The exterior is now a perfectly symmetrical horizontal rounded rectangle, about 1.28 times as wide as tall, gently rounded corners, long straight horizontal edges, flat straight bottom between equal radiused corners, no protrusion anywhere. Center the original thick, soft, rounded geometric w exactly inside it as a large transparent cutout about 74% as wide and 57% as high as the exterior. Preserve the original w, the three rounded peaks and two soft valleys. Solid pure black opaque silhouette. Output a square PNG with a real transparent background and fully transparent w hole. Only black and transparent pixels except edge antialiasing. No tail, no white fill, no app tile, no gradients, no shadows, no texture, no effects, no outer border or outlines or other marks.
```

</details>
