# Release notes draft (the version after 0.3.1)

A draft for Anders, from the 56 commits since 0.3.1 (2026-11-19). No version number, no build and no appcast yet.
When the version is made, this becomes `docs/release-notes/<version>.html` and `.sv.html` (docs/RELEASE.md, step 6).
Kept in plain words; the internal pattern numbers are left out.

## Paid AI always asks first

- Every paid picture job, and every Assistant plan with a paid step, asks before anything is sent, every time.
  Return never starts something that costs money or deletes something; Esc cancels, also in Swedish.
- A paid result is never lost while the window is open. **Add Again** puts it back without paying again, also
  after Undo. When you close a window (or quit) and a paid result isn't in the image any more, Glimmer says so and
  offers to add it as a hidden layer or save it as a PNG file.

## Stop stops

- Stop in Activity stops the work itself, not only the wait. A long local job such as Heal Selection or a batch
  no longer runs on in the background after Stop.
- Stopping a job that Glimmer's Assistant started in Jämmer stops it in Jämmer too.

## It feels more like a Mac app

- **Undo** names exactly what it undoes. A slider drag, a nudge with the arrow keys or a colour drag is one step.
  A result that lands while you drag no longer mixes into your drag.
- **Context menus** on the canvas, on layers, paths, channels and history, with the same commands as the menu bar.
  The canvas menu acts on the layer under the pointer and has **Paste Here**.
- **The pointer and handles** show what a press will do. Handles light up under the pointer and stay reachable at
  the window's edge and beside the floating panels. While you drag, size, offset, angle and position are shown.
- **Keyboard:** ⌫ deletes a layer or a path. Return renames in the Layers and Paths lists, and ⌘C and ⌘V work
  there too. A path can be copied into another document. The digit keys set opacity: 5 gives 50 %, 4 then 5 gives
  45 %. ⌥-click on an eye shows only that layer. With keyboard navigation on, the canvas shows a focus ring.
- **Number fields** take effect as you type, and the arrow keys step them (with ⇧ in larger steps). Double-click or
  ⌥-click a slider to reset it.
- **A disabled command says why**, in the menus and in ⌘K. ⌘K forgives a typo and missing accents.
- **Esc and Return:** Esc cancels a drag in progress, and in a field it only drops what you typed. Return in a
  field never applies a transform or crop; Return on the canvas does.
- **Small things:** dragging near the edge scrolls the view. A snap gives a small tap on a Force Touch trackpad
  and shows its line. Dropped images land where you drop them, and several dropped images are one step.
  Exports are named after the document, and a name can't hide the file or break it. Batch Process remembers its
  settings and says which files it can't read. A deleted brush preset, swatch or action can be brought back from the
  notice that appears. A prompt you typed survives switching panels.
- **Small windows:** a window can't be made so small that tools or buttons are cut off. The tool palette scrolls,
  the buttons at the top fall back to icons, and the options bar and the command bar stay clear of the side panel.
- **View** has a menu item for each panel. **Edit** has Reselect, Swap Colors and Default Colors.
- **Motion:** the marching ants move more calmly, never blinking more than three times a second. With Reduce
  Motion on they stand still, and notices fade instead of sliding in.

## Large documents

- Pattern Fill, Rasterize Layer, Merge Group and the merges need less memory: they no longer keep a second
  copy of the whole layer while they work.
- Autosaving a large document no longer builds a full-size picture for its Finder preview, and neither does
  the Navigator.
- Auto Color, Auto Enhance, the Smart panel and Straighten Document look at a small copy of the picture, so
  Auto Enhance from the menu and the Smart panel's suggestion agree. On very fine detail the result can differ
  slightly from before.
- When macOS says memory is short, Glimmer gives back what it can rebuild, such as parts of the picture out of
  view. Nothing you made is lost, and undo stays. Autosave also keeps less in memory: at most a thirty-second of
  the Mac's memory per document, and nothing while memory is short.
- Open windows share one limit on the parts of the picture they keep out of view, so panning across a large
  document no longer fills the memory.
- Layer styles (shadows, glows, strokes) keep no memory for the parts of the layer where they show nothing. In a
  large test document that was two thirds of what the styles kept.
- **Fill** without a selection stops at the edge of the canvas. It used to reach a little past it, so making the
  canvas bigger afterwards showed a stripe of the fill. A fill of the whole layer also takes almost no memory.

## Photoshop files (waits on Anders's test round)

- **Layer effects** in a Photoshop file come in as Glimmer's own layer styles, which you can edit: drop and inner
  shadows, outer glows, strokes and color overlays. Glimmer draws them its own way, so they can look slightly
  different; the Import Report says how close the picture is. Bevel and emboss, satin, inner glow, and gradient and
  pattern overlays are left out, and the report names them.
- **Text** in a Photoshop file comes in as text you can edit, with its fonts, sizes, colors and alignment. Where it
  looks clearly different in Glimmer, or its font isn't on your Mac, the file's own picture of it is kept as a hidden
  layer under it.
- **Vector masks** on layers of pixels come in as paths you can edit.
- **Gradient fills** come in as gradient fill layers you can edit.
- **Posterize, Threshold and Exposure** adjustment layers come in as Glimmer's own. Glimmer's Posterize now splits the
  levels as Photoshop does.
- **Smart objects** with a picture placed inside the file come in as smart objects you can transform again. Linked ones stay
  pixels, and the files they link to are never opened.

## RAW (waits on Anders's test round)

- The small window shown while a RAW file is developed has a **Stop** button (or Esc), and then nothing opens. If you
  open another RAW file at once, it waits until the stopped one has finished, so two large files are never developed
  at the same time.

## Accessibility

- Every number field has a name for VoiceOver, the Layers panel's Opacity included.

## Swedish

- The Edit menu reads like Apple's Swedish: "Ångra nytt lager", not "Ångra Nytt lager".
- Everything in the window has Swedish, including palette categories and plurals.

## Sibling apps

- Glimmer works with **Drömmer**, the series' presentation app. Drömmer can hand Glimmer a picture to edit and
  get it back when you press ⌘S. Glimmer's Assistant can use Drömmer's operations while Drömmer is open.

## For agents

- An agent can now do whatever the menus and panels do, except painting with a brush. New steps:
  - selection: `expand_selection`, `contract_selection`, `load_channel`, `clear_selection`;
  - colours and text: `set_background`, `update_adjustment`, `set_text`, `read_text`;
  - fills and shapes: `fill_pattern`, `add_fill_layer`, `add_shape`;
  - paths: `add_path`, `fill_path`, `stroke_path`, `path_to_selection`, `rename_path`, `delete_path`, `type_on_path`;
  - on-device effects: `match_color`, `lens_blur`;
  - paid, each needing `allowPaid`: `expand_canvas`, `relight`, `remove_reflections` and `harmonize`.
- Export also writes a web project (`"format": "aips"`).
- `GET /documents/{id}` now also gives an adjustment layer's settings, a fill layer's kind and the document's paths.
- Every number a step takes has its range in the operation's schema (`minimum`, `maximum`).
- A layer's `bounds` are the same in every answer (GET document, `add_image`, `add_text`, `transform_layer`), and
  `overflowsCanvas: true` says when they reach past the canvas. A masked layer's bounds used to differ between them.
- A request is checked in a fixed order before anything runs: unknown names (400), values outside their range
  (422 `out_of_range`), a missing model (`model_missing`), then the price (402). A value can be put right without
  installing anything first.

---

## Svensk sammanfattning

- **Betalt frågar alltid först.** Return startar aldrig något som kostar eller raderar. Ett betalt resultat går inte
  förlorat medan fönstret är öppet: **Add Again** lägger tillbaka det utan ny kostnad. När du stänger fönstret och ett
  betalt resultat inte finns i bilden längre säger Glimmer det och erbjuder att spara det.
- **Stopp stoppar arbetet.** Det gäller också ett jobb som Glimmers assistent startat i Jämmer.
- **Mer Mac-känsla.** Ångra namnger exakt vad som ångras. Det finns kontextmenyer överallt och tydligare pekare och
  handtag. Det finns tangenter för lager och banor, och siffertangenterna sätter opacitet. Sifferfält reagerar medan
  du skriver. Ett avstängt kommando säger varför. Ett litet fönster klipper aldrig bort verktyg, och myrorna
  blinkar lugnare.
- **Svenska och tillgänglighet.** "Ångra nytt lager" som i Apples svenska, och alla sifferfält har namn för VoiceOver.
- **Stora dokument** tar mindre minne: fyllning och sammanslagning, autosparning, fönstren och lagerstilarna håller
  mindre, och Glimmer lämnar tillbaka det som går att bygga om när datorn har ont om minne.
- **Photoshop-filer** (väntar på Anders provrunda): lagereffekter (skuggor, yttre glöd, kontur och färgöverlägg) blir
  Glimmers egna lagerstilar, som går att ändra, och text blir redigerbar text.
- **RAW** (väntar på Anders provrunda): fönstret som visas medan en RAW-fil framkallas har en Stoppa-knapp.
- **Fyllning** utan markering slutar vid bildytans kant. Förut nådde den lite utanför, så en större bildyta efteråt
  visade en rand av fyllningen.
- **Drömmer** är ett nytt syskon: redigera en bild åt Drömmer och spara tillbaka med ⌘S.
- **För agenter:** en agent når nu allt som menyerna och panelerna gör, utom att måla med pensel. Varje tal har sitt
  intervall i schemat, och en förfrågan kontrolleras i en fast ordning innan något körs.
