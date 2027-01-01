# Known rendering issues — October 16, 2026

Investigated the nine `withKnownIssue` comparisons using the existing
ProPresenter 21.4 exports and the independent native 22 text export. No existing
reference PNG, comparison strategy, precision, or perceptual precision changed.

## Resolved

- **Rendering Edge Cases, slide 4:** finite-height layout discarded line
  fragments during fitting and centering. Measuring the full text removes the
  need for the prior link-specific vertical offsets. Positive RTF stroke width
  is an outline-only stroke, not the doubled outside stroke used for a negative
  fill-and-stroke width. The complete native image passes at **0.99 / 0.99**.
- **Media Backgrounds, slide 3:** AppKit enlargement produced harder color
  boundaries than the native export. Core Image affine sampling before
  placement passes at **0.98 / 0.99**. Downsampling remains on the existing
  AppKit path; applying this enlargement path to video made its comparison worse.

Both expected-failure wrappers were removed.

## Feather falloff resolved

The first pass corrected the former filter's squared fill alpha and eroded
stroke interiors, but left five whole-image comparisons below the required
precision. The follow-up fixes the remaining mask rasterization and compositing.

The mask now comes from an inset **vector** path. The renderer draws its fill
and a continuous miter-joined stroke as separate blurred shadows into an 8-bit
device-gray bitmap. Stroke width remains independent of the inset, and dash
patterns affect the paint rather than the mask. Core Graphics clipping applies
that mask while drawing the original fill and stroke, retaining their opacity
and native premultiplied color rounding.

Two coordinate details matter: the mask is generated in top-down coordinates,
and its bounds keep their fractional origin while bitmap width and height are
rounded to the nearest pixel. Building a bottom-up mask, snapping its origin,
or rasterizing before the blur introduces different subpixel coverage. These
rules apply to the geometry without fixture-specific offsets or blur constants.
The inset is implemented with Core Graphics path subtraction and miter joins.

Whole-image matching fractions at the unchanged perceptual precision **0.99**:

| Shape Effects slide | Before follow-up | After | Required |
| --- | ---: | ---: | ---: |
| 11, fill | 0.9763295 | 0.9995072 | 0.99 |
| 12, solid stroke | 0.9784958 | 0.9989803 | 0.99 |
| 13, dashed stroke | 0.9888222 | 0.9994218 | 0.99 |
| 14, fill + solid stroke | 0.9806450 | 0.9993340 | 0.99 |
| 15, fill + dashed stroke | 0.9896809 | 0.9994170 | 0.99 |

All five expected-failure wrappers were removed. The existing exact alpha
assertions remain: slide 14's fill at (600, 240) is 204, and slide 12's inside
stroke at (600, 340) is opaque. Combined feather-and-shadow behavior and
feathered line-fill masks are not independently qualified by these fixtures.

### Independent native check

On October 16, the existing `07 - Shape Effects` presentation in the authorized
local ProPresenter **22 beta build 369098875**, macOS **27.0.1**, was exported via
**File → Export → Slide Images**, **PNG (without slide background color)**,
with **Include Media Actions** enabled. The export contains 15 images at 854×480
in `/tmp/pro-crud-feather-native22`. Slides 11, 12, and 14 are pixel-identical to
the checked-in 21.4 references. Slides 13 and 15 retain small dash-boundary
variations; the tests continue to use the original 21.4 exports unchanged.
The previously selected `ProCRUDTarget22Acceptance-3` presentation was restored.
No library content or output configuration was changed.

Read-only inspection of the installed build's mask routine confirmed grayscale
storage, separate vector fill/stroke shadow passes, fractional bounds and rounded
dimensions. Standalone diagnostic renderings validated these observations
against the independent exports before integration. No application binary,
disassembly, or diagnostic rendering was added to the repository.

## Video fill

Media Elements slide 1 remains at **0.9758685**, below its required **0.98**
matching fraction at **0.99** perceptual precision. Its stored default thumbnail
selects the expected `05` frame; the broad background and white-number colors
match, while sampling around glyphs and the media boundary still differs.
Texture reduction, cubic sampling, alternate interpolation flags, integral
bounds, and hard clipping did not improve the comparison. None was retained.

## Independent native 22 alignment probe

The authorized local app was `/Applications/ProPresenter.app`, ProPresenter
**22 beta build 369098875**, on macOS **27.0.1**. In the existing
`ProCRUDTarget22Acceptance` presentation, the fourth slide's rich text was
selected. The UI confirmed Helvetica Neue Bold Italic, left alignment, no
scaling, and middle vertical alignment. Its text was unchanged.

Changing only vertical alignment to **Top**, then using **File → Export → Slide
Images**, **PNG (without slide background color)** with **Include Media Actions**
enabled, produced the independent diagnostic [Native22TopAlignment.png](Native22TopAlignment.png).
The full export was made to `/tmp/pro-crud-native-top-probe`; the retained image
is its unmodified fourth slide, **854×480**. Middle alignment was restored and
verified in the native inspector afterward.

SHA-256: `cc13cfe82d9d4c6810788e27841fc79031800d5bf1ab94978fbef34777ca39f5`.

The rich text corresponds to the element retained in
`Fixtures/ProPresenter22/Native/Text/RichNativeReexport.pro`, bounds
(66.71875, 44.4444444, 720.5625, 391.1111111). With alpha greater than 100 and
cyan channels greater than 200, the new top-aligned native export's text rows
occupy y=65…98 and y=111…144. The retained middle-aligned native reference has
rows y=209…242 and y=256…289. Both start at x=67. The baseline renderer starts
at x=72 / x=71 and y=203…236 / y=249…282.

The subsequent alignment investigation established the native font-metric
model for unscaled text. TextKit uses zero line-fragment padding. For each line,
the body height is the maximum of its fonts' default line heights and
`maximumCapHeight - 2 * minimumDescender`. Its baseline centers the cap height
within that body, after the line's leading. Vertical alignment uses the union
of these bodies, including the first body's negative origin when an emoji's
metrics exceed the default line fragment. The glyph pass uses the element's
local, flipped coordinate system and clips to its content bounds.

For this fixture, the first body starts at y=-11.5001625 and the used text ends
at y=91.04425048828125. The resulting middle-aligned drawing origin is
y=200.22795600585937 in slide coordinates; top alignment starts at
y=55.944606944444445. These are derived from the fonts and container, not
fixture-specific offsets. Both retained exports now have exactly the same
occupied-pixel sets as the renderer, including the emoji. A regression test
checks both independent exports. ProPresenter 21 rendering and 22 font-scaling
paths retain their existing behavior.

The initial placement correction reduced the sRGB premultiplied difference
from 55,935 bytes to 96 bytes at 32 letter-edge pixels. The same pixels
differed at both alignments.

## Native 22 glyph coverage

In the 22.2 editing trials, a two-line Avenir Next Demi Bold label
provided a separate example with just 20 alpha differences, including
one missing pixel. Changing font smoothing, quantization, color space,
flatness, line batching and bitmap size did not resolve it. A full positive
turn in the flipped local text context produced identical glyph coverage
in that label and in both earlier 854×480 exports. The identity and reverse
turn did not. The residual sine in the Core Graphics transform affects
scan conversion. This reproduces the observed pixels without depending
on a particular glyph coordinate. It does not establish which transform
ProPresenter uses internally.

A separate transparency layer eliminated the one-level RGB differences
where text overlaps a colored panel. Starting the layer before the content
clip avoids multiplying coverage at a fractional left edge. The remaining
12 pixels on Studio slide two belonged to the gap under the “y” of Daybreak.
Snapping the block origin for underlines while leaving the glyph positions
unchanged resolved all 12. Rounding the entire text block moved other glyphs.

Created Studio Typographic Proof (126 operations, 60 text elements) and
Studio Line Heights (56 operations, 28 text elements) in a disposable
local workspace. ProPresenter 22.2 (369229837), macOS 27.0.1 arm64, opened
both presentations. Exported their eight slides with **File → Export →
Slide Images**, PNG without slide background, Include Media Actions on.
The first presentation's protobuf projection was unchanged on reopen.

The same rich RTF at the beta fixture's bounds in the first quadrant of
Line Heights slide one now spans rows 210–283 at alpha above 127, compared
with 205–289 in the beta. Explicit and fallback Apple Color Emoji gave the
same placement. In 22.2 the body uses TextKit's fractional fragment height
minus paragraph spacing, or the cap height and descender extent if taller.
A body taller than its fragment starts at that fragment's origin. The
beta's negative first-line origin is still needed for the older controls.

| Native 22.2 slide | Content | Differing alpha values |
| --- | --- | ---: |
| Typographic Proof 1 | Underlined Avenir Next Italic, 31–76 pt | 0 |
| Typographic Proof 2 | Three lines with 5 pt spacing | 4 |
| Typographic Proof 3 | Fractional element heights and positions | 0 |
| Typographic Proof 4 | Underlined mixed text and emoji | 3 |
| Typographic Proof 5 | Two underlined Helvetica Neue lines | 2 |
| Line Heights 1 | Explicit and fallback fonts, plain and underlined | 0 |
| Line Heights 2 | Mixed text and emoji, 28–53 pt | 0 |
| Line Heights 3 | Three underlined Helvetica Neue lines | 7 |

Each difference was one alpha level on an underline edge. No pixel changed
between transparent and occupied. The four zero-difference slides also
matched all color channels. Those PNGs and both input histories are
[retained controls](../../../../Fixtures/ProPresenter22/Native/Editing22.2/README.md#text-geometry).
Regressions compare exact full-color output using the existing precision.
Studio and First Light also match from both the workspace histories and
native presentation exports. Of the original nine issues, only video fill
remains.

## Validation

The full `swift test` run after the native 22 alignment correction passed
507 core tests with the two remaining known issues above, all 100 CLI tests,
and the environment-preflight test. The new placement test passed both top
and middle alignment cases against the independent native exports.
The focused Shape Effects run passed all 16 tests, including the five feather
comparisons and exact feather-opacity assertions, with no known issues.
Tests used normal parallel execution without serialization. SwiftFormat ran
on the changed Swift files, and strict SwiftLint passed for the repository.
