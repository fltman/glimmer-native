# The series' look: tokens and how to use them

Taken from Glimmer's `App/Theme.swift` and `GlimmerCore/StatusKind.swift` (2026-11-25), as a shared reference for
Flimmer, Jämmer and Drömmer. The contrast figures are WCAG 2.1 ratios, calculated from the hex values below (sRGB,
relative luminance). Where a colour sits on a translucent surface, the figure is for the blended result.

## The editor is dark

The document window is always dark: `.preferredColorScheme(.dark)`, whatever the Mac is set to. Images are judged
against a near-black surround. Settings, sheets and alerts follow the system (light or dark). The status colours
below have a light pair for those.

## Tokens

| Token | Hex | What it is for |
|---|---|---|
| `background` | `#0C0D11` | The canvas surround and the window behind everything. |
| `panel` | `#16171C` | Floating chrome: panels, chips, the options bar (drawn at 96 % over `background`). |
| `raised` | `#1F2027` | Something lifted inside a panel: the assistant's messages, a secondary button. |
| `edge` | `#2C2E37` | Hairline borders between surfaces. Decorative only: 1.3 : 1 on `panel`. |
| `ink` | `#E8E9EF` | Text and icons that matter. |
| `muted` | `#969AA7` | Secondary text, labels, a chip that is off. |
| `accent` | `#6D7DFF` | Indigo: text, icons, borders and selection on dark surfaces. |
| `accentFill` | `#5563E8` | Indigo for filled surfaces carrying white text. |
| `fieldEdge` | `muted` at 60 % | The outline of a text or number field. |

## Contrast

| Foreground | On | Ratio | Use |
|---|---|---|---|
| `ink` | `background` / `panel` / `raised` | 16.0 / 14.8 / 13.4 | Body text anywhere. |
| `muted` | `background` / `panel` / `raised` | 6.9 / 6.4 / 5.8 | Secondary text; passes 4.5 : 1 everywhere. |
| `accent` | `background` / `panel` / `raised` | 5.6 / 5.1 / 4.7 | Accent text and icons; passes 4.5 : 1 on all three. |
| white | `accentFill` | 4.8 | Prominent buttons, your own chat messages. |
| white | `accent` | 3.5 | **Fails** for text: never put white text on `accent`. |
| `fieldEdge` | `panel` | 3.1 | A field's outline meets the 3 : 1 for non-text UI. `edge` (1.3) does not. |
| `ink` | an "on" chip (`accent` 35 % over `panel`) | 8.7 | The chip's title when it is on. Its `accent` border is 3.0 against the fill. |
| `ink` / `muted` | the hover veil (white 8 % over `panel`) | 11.8 / 5.1 | Text stays readable under the hover highlight. |

### `accent` or `accentFill`

- **`accent`** for anything drawn *on* a dark surface: links, an icon that is on, a selected row's tint, the border
  of an "on" chip, a handle or guide that is active.
- **`accentFill`** for anything that *is* a coloured surface with white text on it: the default/prominent button
  (`.tint(Theme.accentFill)` on the window), the person's own messages in the assistant, a prominent button in a
  panel. Dimmed when disabled (Glimmer uses 40 % opacity on the send button), never swapped for `accent`.
- Rule of thumb: if white text sits on it, it is `accentFill`.

## Status colours (`StatusKind`)

Errors, warnings, notices and success share one table (SIBLINGS.md "Tillstånd i fönstret"). The symbol carries
the colour and the text says the kind in words ("Error:"), so colour is never the only signal.

| Kind | Dark (on `panel`) | Light (on white / on `#ECECEC`) |
|---|---|---|
| error | `#FF6B6B` 6.4 | `#C22A26` 5.7 / 4.9 |
| warning | `#FFB340` 10.0 | `#9A5600` 5.7 / 4.8 |
| notice, working | `#969AA7` 6.4 | `#5F636F` 6.0 / 5.1 |
| success | `#4CD787` 9.7 | `#1A733D` 5.9 / 5.0 |

## Shared pieces

### `panelSurface(cornerRadius: 12)`

A floating chrome surface: `panel` at 96 % opacity, a 1 pt `edge` border, and a soft shadow (black 35 %, radius 14,
y 6). Use it for anything that floats over the canvas: the side panel, the options bar, the omnibar, toasts.
Don't nest one inside another; inside a panel, use `raised` for lifted parts.

### `ChromeChip`

The small labelled buttons along the top of the canvas (in Glimmer: AI, Tools, Layers, Export).

- Off: `muted` title and icon on `panel` 96 %, `edge` border.
- On: `ink` title on `accent` at 35 %, `accent` border. The accessibility element is marked selected.
- Icon `.callout` weight medium at small scale, title `.callout`, 6 pt between them, 10 pt side padding.
- `minHeight: 28`, not a fixed height, so it grows with larger text. Corner radius 8.
- `HoverHighlight` with the same radius. The whole chip is the hit area (`.contentShape(.rect)`).
- `showsTitle: false` for a narrow window. The label stays as its accessibility label.

### `HoverHighlight` (`.hoverHighlight(cornerRadius:)`)

A veil of `Color.primary` at 8 % while the pointer is over a plain-style button or row, so it shows it can be
clicked (SIBLINGS.md "Komfort"). Nothing on a disabled control (`isEnabled`), and it never takes clicks
(`allowsHitTesting(false)`). Use it on every `.buttonStyle(.plain)` control and clickable row. System-styled
buttons already react to hover.

## Motion

- Short and calm. Everything that moves by itself stands still with Reduce Motion.
- Nothing flashes more than three times a second (WCAG 2.3.1, SIBLINGS.md 9d56b54). Glimmer's marching ants step 4 times
  a second (two flashes, `CanvasRenderer.antStepsPerSecond`, tested by sampling). The icon's glow breathes once in
  four seconds.
- A toast slides in, or fades in with Reduce Motion.

## Checking a new colour

Before adding a token, calculate its ratio against every surface it can stand on (`background`, `panel`, `raised`,
and the "on" and hover blends), and put it in the table above. Text needs 4.5 : 1, large text and non-text UI
(borders that matter, icons that are the only label) 3 : 1. `StatusKind.contrast(_:_:)` in GlimmerCore calculates
it; Glimmer's StatusKindTests assert the status table.
