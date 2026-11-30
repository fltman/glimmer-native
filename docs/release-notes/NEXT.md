# For the next version's release notes

Collected here as things are merged; moved into `docs/release-notes/<version>.html` when the version is made (docs/RELEASE.md, step 6). Not shipped by itself.

(Everything collected up to 2026-11-17 is in `0.3.0.html`.)

(Everything collected up to 2026-11-19 is in `0.3.1.html` and `0.3.1.sv.html`.)

(Everything collected up to 2026-11-28 is in `0.4.0.html` and `0.4.0.sv.html`.)

## Since 0.4.0

- **A new adjustment layer takes the selection as its mask**, as in Photoshop: select the sky, choose Exposure, and only the sky changes. In the window the selection is then dropped (one undo step). Without a selection the adjustment covers the whole image, as before.
- **Behaviour change for agents:** the API's `add_adjustment`, and saved actions, now mask the new layer to the selection when there is one. The selection is kept, so the steps after it still act inside it. The step's info says `"masked": true`. Deselect first for an adjustment over the whole image.
- **The omnibar and ⌘K:** "add layer mask" lists Reveal All first (Reveal Selection while there is a selection), as Photoshop's menu does. Words typed as they stand in a command's name ("reveal all") find that command before "Ask the assistant". Equally good matches keep the same order every time.
- **Agents:** the settings inside a step's `params` (an adjustment's sliders, a filter's fields) are held to their ranges like the step's own values: 422 `out_of_range`, for example `add_adjustment: params.brightness must be -1…1; it was -30.` A model's Photoshop-scale value no longer blackens the photo.
- A sibling's waveform that is still being made, or silent, is asked for again; then the step fails with the reason instead of drawing a flat line.
- The price question shows a job's quoted prompt once, not inside a second pair of quotes.
- **History names an agent's changes by what they did and who asked:** "Add Text · Agent", "Add Text and 2 More · Flimmer", instead of "Agent Edit" for all of them. The API's undo and redo answer with the same name in English.
- **Straighten Document finds a page that runs off the photo**, and keeps only what the photo shows of it: Glimmer used one of macOS's two detectors whenever it answered, even with a weak guess, and missed a page the other was sure of. A corner beyond the photo's edge no longer leaves an empty wedge.
- **Agents:** `run_command` with `image.straightenDocument` waits until the new document is open, and fails with reason `not_found` when there is nothing to straighten, instead of answering done.
- **Select Sky and Magic Select follow the photo's edges.** The model's mask used to be stretched from 256 × 256, so its edge ran in steps beside tree tops and ridges, and an adjustment masked by it left light blocks of sky. The edge is now moved onto the photo's own colours: tree tops and snowy peaks keep a clean edge.
