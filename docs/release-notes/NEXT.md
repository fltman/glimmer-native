# For the next version's release notes

Collected here as things are merged; moved into `docs/release-notes/<version>.html` when the version is made (docs/RELEASE.md, step 6). Not shipped by itself.

(Everything collected up to 2026-11-17 is in `0.3.0.html`.)

(Everything collected up to 2026-11-19 is in `0.3.1.html` and `0.3.1.sv.html`.)

(Everything collected up to 2026-11-28 is in `0.4.0.html` and `0.4.0.sv.html`.)

(Everything collected up to 2026-11-30 is in `0.5.0.html` and `0.5.0.sv.html`.)

(Everything collected up to 2026-12-02 is in `0.5.0.html` and `0.5.0.sv.html`.)

(Everything collected up to 2026-12-02 for 0.5.1 is in `0.5.1.html` and `0.5.1.sv.html`.)

(Everything collected up to 2026-12-03 for 0.5.2 is in `0.5.2.html` and `0.5.2.sv.html`.)

## Since 0.5.2

- For agents: `transform_layer` scales a smart object from its current size, as it does a pixel layer, so scaling by 50 twice gives 25 %; `degrees` adds to the layer's rotation. Before, a smart object's percent was of its original image. / För agenter: `transform_layer` skalar ett smart objekt från dess nuvarande storlek, som ett pixellager, så att skala med 50 två gånger ger 25 %; `degrees` läggs till lagrets vridning. Förut räknades ett smart objekts procent från originalbilden.
- For agents: `apply_filter` on a smart object adds a smart filter to it, as the Filter menu does. Before, the filter went to the pixel layer underneath, often out of sight, and made that the active layer. When a filter or fill does fall back to another layer, the active layer stays as it was and the step names the layer it worked on. / För agenter: `apply_filter` på ett smart objekt lägger till ett smart filter på det, som Filter-menyn gör. Förut hamnade filtret på pixellagret under, ofta dolt, och det blev aktivt lager. När ett filter eller en fyllning går till ett annat lager förblir det aktiva lagret detsamma, och steget säger vilket lager det verkade på.
- For agents: `DELETE /api/v1/documents/{id}` closes a document the API opened; one not saved to a file closes only with `{"discard": true}`. Documents the person opened are never closed this way. / För agenter: `DELETE /api/v1/documents/{id}` stänger ett dokument som API:t öppnade; ett som inte är sparat till fil stängs bara med `{"discard": true}`. Dokument som personen öppnat stängs aldrig så.
