# Glimmer <VERSION>: release notes draft

A draft for Anders, from the 112 commits since 0.3.1 (2026-11-19 to 2026-11-28). Anders picks the version; until
then it is <VERSION>. No build and no appcast yet. When the version is made, the English part becomes
`docs/release-notes/<VERSION>.html` and the Swedish part `docs/release-notes/<VERSION>.sv.html` (docs/RELEASE.md,
step 6). Kept in plain words; the internal pattern numbers are left out. The scope is frozen (2026-11-28): only
release preparation and fixes from here.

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
- **macOS's own keys stay macOS's:** while you type in a text field or a text layer, ⌘G, ⇧⌘G, ⌘E and ⌘J do what they
  do in text everywhere on the Mac (Find Next, Find Previous, Use Selection for Find, Jump to Selection). Elsewhere
  they keep the layer commands Photoshop users know: New Layer via Copy, Group, Ungroup and Merge Down.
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

Glimmer reads more of a Photoshop file as something you can go on editing. Every part it leaves out is named in the
Import Report, which also says how close Glimmer's picture is to the one saved in the file.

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
- **Smart objects** with a picture placed inside the file come in as smart objects you can transform again, placed
  as they were, perspective included. Where Glimmer's picture of one differs clearly (a warped one, for example), the
  file's own pixels show and the smart object lies hidden under them, to switch on when you want it. Smart objects
  linked to a file outside stay pixels, and the files they link to are never opened, looked for or followed.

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
- A step ends only once its work is in the document, so the next step sees it (a filter or an AI job used to
  still be running). A request that takes longer than 50 seconds answers 202 with its job, still running, instead of
  an answer that hangs; one that has ended answers with its results.
- A request is refused in a fixed order, the same in all the series' apps: what is wrong with the request itself
  (unknown names, values outside their range), then the document, then what is missing (a model not installed, a
  selection a paid step needs), then the price (402). A value can be put right without installing or paying first.

---

## På svenska

Glimmer <VERSION>, från de 112 ändringarna sedan 0.3.1.

### Betalt frågar alltid först

- Varje betalt bildjobb, och varje plan från assistenten med ett betalt steg, frågar innan något skickas, varje gång.
  Return startar aldrig något som kostar pengar eller raderar något, och Esc avbryter.
- Ett betalt resultat går inte förlorat medan fönstret är öppet. **Add Again** lägger tillbaka det utan ny kostnad,
  också efter Ångra. När du stänger ett fönster och ett betalt resultat inte finns i bilden längre säger Glimmer det
  och erbjuder att lägga till det som ett dolt lager eller spara det som PNG.

### Stopp stoppar

- Stoppa i Activity stoppar själva arbetet, inte bara väntan. Ett långt lokalt jobb, som Laga markering eller en
  batch, fortsätter inte i bakgrunden efter Stoppa. Ett jobb som assistenten startat i Jämmer stoppas där också.

### Mer Mac-känsla

- Ångra säger exakt vad som ångras. Ett reglagedrag, en knuff med pilarna eller ett färgdrag är ett steg.
- Kontextmenyer på bilden, lagren, banorna, kanalerna och historiken, med samma kommandon som menyraden. Menyn på
  bilden gäller lagret under pekaren och har **Paste Here**.
- Pekaren och handtagen visar vad ett tryck gör, och handtagen går att nå vid fönsterkanten. Medan du drar visas
  storlek, förskjutning, vinkel och läge.
- **macOS egna tangenter:** medan du skriver i ett textfält eller ett textlager gör ⌘G, ⇧⌘G, ⌘E och ⌘J det de gör
  i text överallt på Macen (sök nästa, sök föregående, använd markeringen för sökning, hoppa till markeringen).
  Annars är de lagerkommandona som Photoshop-vana känner igen.
- Tangenter: ⌫ raderar ett lager eller en bana, Return byter namn, och ⌘C och ⌘V fungerar i listorna. Siffertangenterna
  sätter opacitet: 5 ger 50 %, 4 och sedan 5 ger 45 %. ⌥-klick på ett öga visar bara det lagret.
- Sifferfält verkar medan du skriver, och pilarna stegar dem. Dubbelklick eller ⌥-klick på ett reglage återställer det.
- Ett avstängt kommando säger varför, i menyerna och i ⌘K. ⌘K förlåter stavfel och saknade accenter.
- Esc avbryter ett pågående drag och släpper i ett fält bara det du skrev. Return i ett fält verkställer aldrig en
  omformning; Return på bilden gör det.
- Ett litet fönster klipper aldrig bort verktyg eller knappar. Myrorna rör sig lugnare och står stilla med Minska
  rörelse.

### Stora dokument

- Mönsterfyllning, Rasterize Layer och sammanslagningar tar mindre minne. Autosparning och Navigator gör sin bild i
  liten storlek. Auto Color, Auto Enhance, Smart-panelen och Straighten tittar på en liten kopia av bilden.
- När datorn har ont om minne lämnar Glimmer tillbaka det som går att bygga upp igen. Inget du gjort försvinner, och
  Ångra finns kvar. Alla fönster delar på en gräns för det de sparar utanför det som syns, och lagerstilar håller inget
  minne där de inte visar något.
- **Fyllning** utan markering slutar vid bildytans kant.

### Photoshop-filer (väntar på Anders provrunda)

Glimmer läser mer av en Photoshop-fil som något du kan fortsätta redigera. Det som inte kommer med står i
importprotokollet, som också säger hur nära Glimmers bild ligger filens egen.

- **Lagereffekter** (skuggor, yttre glöd, kontur och färgöverlägg) blir Glimmers egna lagerstilar, som går att ändra.
- **Text** blir text som går att skriva i, med typsnitt, storlek, färg och justering. Ser den tydligt annorlunda ut,
  eller saknas typsnittet, finns filens egen bild av texten kvar som ett dolt lager under.
- **Vektormasker** på pixellager blir banor som går att ändra.
- **Övertoningsfyllningar** blir Glimmers övertoningslager.
- **Posterize, Threshold och Exposure** blir Glimmers egna justeringslager. Glimmers Posterize delar nu upp nivåerna
  som Photoshop gör.
- **Smarta objekt** med en bild inuti filen blir smarta objekt som går att omforma igen, placerade som de var, också
  i perspektiv. Ser ett tydligt annorlunda ut (till exempel ett förvrängt), visas filens egna pixlar och det smarta
  objektet ligger dolt under. Smarta objekt som är länkade till en fil utanför förblir pixlar, och filen de pekar på
  öppnas aldrig.

### RAW (väntar på Anders provrunda)

- Fönstret som visas medan en RAW-fil framkallas har en **Stoppa**-knapp (eller Esc). Öppnar du en ny RAW-fil direkt
  väntar den in den stoppade, så två stora filer framkallas aldrig samtidigt.

### Tillgänglighet och svenska

- Alla sifferfält har namn för VoiceOver, också Opacity i lagerpanelen.
- Edit-menyn läser som Apples svenska: "Ångra nytt lager", och allt i fönstret finns på svenska.

### Syskonen

- Glimmer fungerar med **Drömmer**: Drömmer kan ge Glimmer en bild att redigera och få tillbaka den när du trycker ⌘S.

### För agenter

- En agent når allt som menyerna och panelerna gör, utom att måla med pensel, med nya steg för markering, text,
  fyllningar och former, banor, effekter på datorn och fyra betalda AI-verktyg (som kräver `allowPaid`).
- Ett steg är klart först när dess arbete finns i dokumentet. En förfrågan som tar längre än 50 sekunder svarar 202
  med jobbet, som fortfarande körs, i stället för att hänga.
- En förfrågan nekas i samma ordning i alla seriens appar: fel i själva förfrågan, sedan dokumentet, sedan det som
  saknas, sedan priset. Varje tal har sitt intervall i schemat.
