# Documents and Files

This chapter covers how Glimmer saves your work, how you bring images in, and how you get finished images out.

## The .glimmer document

Glimmer saves your work as a `.glimmer` document. It keeps everything you need to go on editing:

- all layers, with their blend modes, opacity, masks, layer styles and clipping;
- adjustment layers, fill layers and shapes, with their settings;
- smart objects and their smart filters;
- editable text layers;
- groups;
- paths from the Pen tool;
- guides, the grid, rulers and the snap setting;
- the document's blending choice (**Image › Blend Colors in Gamma Space**).

The undo history and the current selection are not saved. When you open a document again, the History panel starts empty.

A `.glimmer` document is a package: Finder shows it as one file. Each side can be up to 32,768 pixels.

### How large a document can be

Three things limit a document:

- **Each side** can be up to 32,768 pixels (30,000 in Image Size and Canvas Size).
- **The canvas** must fit your Mac's memory. Glimmer keeps pixels in 16-bit floating point, which takes 8 bytes a pixel, and one full layer may use at most two fifths of the memory. On a Mac with 16 GB that is about 850 megapixels, for example 29,000 × 29,000; on a Mac with 8 GB it is half of that. A larger new document or resize is refused, and the message gives the numbers.
- **Many large layers** matter long before the canvas limit. A measured example: a 6000 × 4000 document with 60 layers (three full-size layers, thirty photo layers, twelve smart objects, layer styles) takes about 5.5 GB of memory and is about 700 MB on disk. How long it takes to save is mostly the speed of the disk. On the external USB disk it was measured on, a save took about 30 seconds, of which about 21 seconds were the writing itself; on the Mac's internal disk, which measured twelve times faster, the same writing takes about 2 seconds (calculated from the disk's speed, not timed). The same document at 12,000 × 8,000 has four times the pixels; by calculation, not measurement, it needs about 20 GB, more than a 16 GB Mac has.

When a document needs more than about three fifths of your Mac's memory, Glimmer tells you once. It keeps working, but it may get slow. Merging layers you no longer need apart, or making the image smaller with **Image › Image Size…**, helps.

An image you open can have up to 256 megapixels.

### Saving and autosave

Glimmer uses the standard Mac document system, so you save, rename, duplicate and move documents with the usual commands in the **File** menu. Choose **File › Save** (⌘S) to give a new document a name and a place.

Glimmer saves your changes in the background as you work. Untitled documents are kept too, so they come back after you quit and reopen Glimmer (when macOS reopens windows; if it does not, macOS asks at Quit whether to keep a new document). To go back to an earlier state of a saved document, use **File › Revert To**.

#### What a sudden stop costs

If Glimmer stops without quitting (a crash, a forced quit, a power cut), this is what is lost. The figures were measured on one Mac in November 2026.

| The document | Kept | What a sudden stop can cost |
|---|---|---|
| A document under about 100 MB when saved | A second after each step | The step under way, and at most what you did in the last second or so. A stop 3 seconds after an edit kept the edit. |
| A larger document | When macOS autosaves, on its own clock | What you did since the last autosave. A stop 6 seconds after an edit lost the edit; 20 seconds after, it was kept. |
| An image you are editing for Flimmer, Jämmer or Drömmer | After every step, in Glimmer's own record, whatever its size | The step under way. |

For an image from Flimmer, Jämmer or Drömmer, a step that changes pixels writes the whole layer it touched (43 MB took about a quarter of a second for a 24-megapixel layer), without holding up your work. If the disk has no room for a step, the window says so and what was kept before stays kept.

Every edit is an undo step. Choose **Edit › Undo** (⌘Z) and **Edit › Redo** (⇧⌘Z, or ⌘Y). The menu names the step, for example "Undo Brush Stroke". How many steps Glimmer keeps, and how much memory they may use, is set in **Settings › Performance**.

### Duplicate Image

**Image › Duplicate Image** opens a copy of the whole document in a new window, named after it with "copy", as Photoshop's Duplicate does: every layer, mask, path and guide. The copy has no selection and no history of its own yet, and it isn't saved until you save it. Use it to try a bold change next to the original.

### Finder previews

Each saved document carries a small thumbnail and a larger preview. Finder uses them for the document's icon, and Quick Look shows the preview when you select the document and press Space.

## Opening images

Choose **File › Open…** (⌘O). The Open panel accepts `.glimmer` documents, images and projects from Glimmer for the web (`.aips`). You can select several files at once.

Glimmer opens any image format that macOS itself can read, such as JPEG, PNG, HEIC, TIFF, WebP, GIF and BMP. For files with several images or pages, Glimmer uses the first one. Each side can be up to 32,768 pixels.

An opened image becomes a new, untitled document with the image as its only layer. The layer takes the file's name. Glimmer never writes back to the original file. When you save, you create a `.glimmer` document, and to get an image file again you export.

The one exception is an image that Flimmer, Jämmer or Drömmer hands you to edit. Then **File › Save Back to** *name* (⌘S) writes it back into the same file, in the same format, when you choose to. Autosave still never touches the file. See [Editing an image for Flimmer](13-automation.md#editing-an-image-for-flimmer).

When Glimmer reads an image, it:

- turns the image upright according to its camera orientation;
- converts the colors from the image's embedded color profile.

You can also open files from Finder: drag them onto the Glimmer icon in the Dock, or Control-click a file and choose **Open With › Glimmer**.

## Photoshop files

Glimmer opens Photoshop files (PSD, and the large-document form PSB) with their layers, as a new, untitled Glimmer document. The Photoshop file itself is never changed. Open one with **File › Open…** or by dragging it onto Glimmer.

What comes through as it was, for RGB and grayscale files with 8 or 16 bits per channel:

- Layers of pixels, with their names, positions, transparency, opacity and visibility.
- Groups, open or closed, and clipping.
- Layer masks, including masks that are switched off.
- The blend modes Glimmer has, which is all of Photoshop's except Dissolve.
- Solid color fill layers, and shapes filled with one color: they come in as fill layers with their outline, which you can go on editing.
- Levels, Curves, Invert, Posterize, Threshold and Exposure adjustment layers. A Curves layer from a Photoshop file keeps its points and runs between them as Photoshop draws it. Threshold and Exposure layers come within about 1 % of Photoshop's picture.

The document is set to blend colors the way Photoshop does (**Image › Blend Colors in Gamma Space**), so that half-transparent layers look as they did.

What does not come through in this version, and what happens instead:

- **Text** comes in as Glimmer's editable text: the words, the font, size, color, tracking, leading and alignment, also of single words, point or box text, rotated or not, and the warps Glimmer has. Glimmer sets text its own way, so a line can break or space a little differently. Where the text looks clearly different, or its font isn't on your Mac, the file's own picture of it is kept as a hidden layer under it, *<name> (as in the file)*, and the report says so. Vertical text, justified alignment, faux bold and italic, and warps Glimmer doesn't have are left out, and the report names them.
- **Smart objects** whose placed file is inside the Photoshop file and is a picture (PNG, JPEG, TIFF, HEIC, or a Photoshop file, taken as its flattened picture) become Glimmer's smart objects, placed and transformed as they were, perspective included, so you can transform them again without losing detail. Their smart filters and warps are left out, and the report names them. Where Glimmer's picture of one looks clearly different (a warped one, for example), the file's own pixels of it are the layer you see, so the document looks as the file did, and Glimmer's smart object lies hidden under it, *<name> (smart object, differs from the file)*; switch it on to work with it. The report says how many. A smart object **linked** to a file outside the Photoshop file stays the file's pixels of it: Glimmer never opens, looks for or follows that file. Other placed files (Illustrator, PDF, camera raw) stay pixels too, and the report says so.
- **Gradient fills**, and shapes filled with a gradient, come in as Glimmer's gradient fill layers, which you can edit. Linear and radial gradients keep their colors, transparency, angle, scale and offset. Angle, reflected and diamond gradients become linear, midpoints away from halfway are drawn Glimmer's way, and the report says so. Noise gradients are left out. Where the gradient lies on its layer follows Photoshop's settings; it has not yet been checked against a file Photoshop wrote, and the report says how close the picture is.
- The other **adjustment layers**, **pattern fills**, and shapes with an inverted outline are left out. Brightness/Contrast and Hue/Saturation are among them: Glimmer has its own, but Photoshop's are drawn differently (Hue/Saturation's color ranges, for one), so they would not look the same.
- **Layer effects**: drop and inner shadows, outer glows, strokes and color overlays become Glimmer's own layer styles, which you can edit (**Layer › Layer Style…**). Glimmer draws them its own way, so they can look slightly different; the report says how close the picture is. Bevel and emboss, satin, inner glow, and gradient and pattern overlays are left out, and the report names them. Of several effects of one kind, the first is kept.
- **Vector masks** on layers of pixels come in as the layer's vector mask, which you can edit as a path in the Paths panel. An inverted one becomes the layer's mask, and can't be edited as a path; the report says so.
- A layer in the **Dissolve** blend mode comes in as Normal.
- Files in **other color modes** (CMYK, Lab, indexed color, duotone, multichannel, bitmap) and files with **32 bits per channel** open as one layer: the flattened picture saved in the file, converted to RGB by macOS. Their layers are not read.

Nothing is dropped silently. When the file has opened, an **Import Report** lists, layer by layer, what did not come through and what was done instead; if everything came through, it says so in one line. Glimmer also compares its own picture of the layers with the flattened picture that the file carries, and the report says whether they match or how much they differ. The report is saved with the Glimmer document: **File › Import Report…** shows it again, also after you have closed and reopened the document.

A file larger than Glimmer's limit for your Mac is refused, with the same message as for other images. A damaged file is refused with a reason rather than opened in part.

Glimmer reads these files with its own code, written from Adobe's published description of the format. What that has been tried against:

- Files that Glimmer's own tests generate, and fifty small test files from two open-source projects, most of them written by Photoshop, and two large layered files (the larger a 228 MB PSB of 3,642 × 2,160 pixels with ten layers, nine of them smart objects).
- In those files, Glimmer's picture of the layers matches the picture saved in the file for: layers of pixels, groups, shapes filled with one color, layer masks, half-transparent layers, 16 bits per channel, the large-document form PSB, the Normal, Multiply, Darker Color and Lighter Color blend modes, Levels, Curves, Invert and Posterize adjustment layers, smart objects placed and transformed as they were (also in perspective), and text (as pixels) in most of the files.
- Text differs slightly along the edges of the letters in a few files (under 1 % of the pixels). That is consistent with a Photoshop setting for how text is blended, which is not stored in the file; it has not been confirmed.
- The picture differs, and the report says why, for: the Dissolve blend mode, the adjustment layers Glimmer leaves out, the layer effects Glimmer doesn't have, and warped smart objects.
- CMYK and Lab files and files with 32 bits per channel opened as their flattened picture, as described above.
- Eighteen of the files with their ends cut off or single bytes changed, tens of thousands of ways: each was refused or opened, none crashed.

Two things these files taught Glimmer to say:

- A Photoshop file saved with **Maximize Compatibility** off carries no flattened picture. Glimmer still reads its layers, and the report says that there was nothing to compare with. If Glimmer can't read the layers of such a file (CMYK, for example), it refuses the file and says why, rather than open a blank page.
- A shape that has both its outline and a painted mask comes in with the two merged into one mask. It looks the same; the outline can no longer be edited as a path, and the report says so.

The two large files opened in two and six seconds on the Mac they were tried on, with Glimmer's picture matching the file's. What has not been tried: files larger than those, and files from Photoshop versions other than the few that wrote these. If a Photoshop file opens wrongly, the report is the first place to look, and the Photoshop file itself is untouched.

### Exporting a Photoshop file

Choose **File › Export…** and click **Photoshop File…**. A sheet shows what the file will hold before you save it; choose 8 or 16 bits per channel, then **Save…**.

Written as what they are: layers of pixels, groups, masks, names, opacity, visibility, clipping, blend modes, solid color fills, shapes with their outline, and Levels, Curves and Invert adjustment layers. The file also holds a flattened picture of the whole document, so a program that doesn't read layers still shows the right image.

Written as layers of pixels that look the same: text, smart objects, gradient and pattern fills, and layers with effects. You can't edit them as text, smart objects or effects in the file. Not written as layers: the other adjustment layers; the flattened picture still shows what they do. A mask's feather and density are not written. The sheet lists each of these for your document.

If your document blends colors in linear light (**Image › Blend Colors in Gamma Space** is off, which is Glimmer's default), other programs will blend the same layers differently. The sheet says so, with how different they will look measured on your document, and lets you choose between writing the layers as they are and merging them into one layer that looks right everywhere.

What has been verified: Glimmer reads its own Photoshop files back with every setting above intact and the picture unchanged, and macOS (Preview, Quick Look) shows their flattened picture. The layers have not been tried in Photoshop itself, or in any other program that reads them. Keep the Glimmer document; the Photoshop file is a copy for someone else.

## Adding images to a document

There are three ways to add an image to the document you are working on. Each one adds the image as a new layer, centered on the canvas, above the active layer.

### Place Image

Choose **File › Place Image…** (⌥⌘P) and pick one or more images. Each image becomes its own layer.

### Paste

Choose **Edit › Paste** (⌘V).

- If you copied pixels in Glimmer (⌘C or ⌘X), they are pasted back in place as a new layer called "Pasted Layer".
- Otherwise Glimmer pastes an image from the clipboard. This can be an image file you copied in Finder or image data copied from another app (PNG, TIFF or JPEG).

### Paste Into

**Edit › Paste Into** (⌥⇧⌘V) pastes into the selection, as in Photoshop: what you copied lands on a new layer, centred on the selection, with the selection as its mask, so it shows only there. Select the sky and paste a new one into it, or paste a photo into a frame. The selection goes away, and the paste is one undo step. You can move the pasted layer afterwards and the mask stays put. It takes pixels you copied in Glimmer or image data from another app (PNG or TIFF). While you type text, ⌥⇧⌘V is the text's own Paste and Match Style instead.

### Drag and drop

Drag image files from Finder, or an image from another app, onto the canvas. The canvas is outlined while it would take the image, and the image is placed where you drop it, as a new layer. Several images dropped at once are one undo step. You can also drop image files on the panels or anywhere else in the window: the window is outlined, and the image is placed in the middle of the canvas.

### Into an empty document

If the document is new and untouched, a placed, pasted or dropped image does not become a layer on the blank canvas. It becomes the document instead, at the image's own size. This is the quickest way to start from a photo in an open window.

### Automatic layer names

When you place, paste or drop an image whose name says nothing about it, such as "IMG_1234", "DSC0042" or "Pasted Layer", Glimmer looks at the image on your Mac and renames the layer after what it shows. A name you chose yourself is never changed.

## Camera RAW files

A camera's RAW file (DNG, CR3, RAF, ORF, RW2 and others) opens as a new document with one layer that keeps the RAW file itself. The picture you see is developed from it, and you can develop it again at any time with other settings, without losing quality: choose **Layer › Develop…** with that layer selected.

While the file is developed, a small window says so. Its **Stop** button (or Esc) closes it, and nothing opens. If you open another RAW file at once, it waits until the one you stopped has finished, with the window saying *Finishing the previous file…*, so that two large files are never developed at the same time.

The Develop sheet shows the picture and these controls: **Exposure** (in stops), **Temperature** and **Tint** (white balance; tick *Click the picture to set what should be gray* and click something that should be neutral), **Shadows**, and, where the file allows it, **Contrast**, **Sharpness**, **Noise reduction**, **Color noise reduction**, **Recover highlights** and **Lens correction**. **As Shot** goes back to the camera's own white balance and the standard values. **Develop** puts the new picture in the layer as one undo step.

The picture in the sheet follows the controls as fast as your Mac develops the file. For most cameras that is at once; for very large files (around 50 megapixels) it can lag by up to a second or two, and the first picture after the sheet opens takes a few seconds. A line under the picture says when it is catching up. What you see when it has caught up is what you get.

**Lens correction** uses the correction the camera stored in the file. It reshapes the whole picture a little, not only the corners.

Things to know:

- Glimmer develops RAW files with the decoder built into macOS. Which cameras and recording modes work is decided by macOS, and newer cameras arrive with system updates. Some compressed recording modes are not supported even for cameras that otherwise are; another recording mode of the same camera may work. If macOS gives no developed picture, Glimmer says so and opens the preview stored in the file, if there is one, as an ordinary picture.
- The RAW file is saved inside the Glimmer document, so the document grows by the size of the RAW file. Files over 512 MB are not kept.
- The layer remembers which version of the decoder it was developed with, so an old document looks the same after a system update.
- If you paint on the layer or change its pixels, developing again replaces those changes; the sheet warns you first. Masks, opacity, blend mode and effects stay.
- Sidecar files (XMP) and settings from other programs are not read.

What this has been tried with: files from six cameras and phones (Apple, Google, Canon, Fujifilm, OM System, Panasonic). Files in lossy-compressed modes from two others (Nikon, Sony) were not developed by macOS.

## Glimmer for the web projects (.aips)

Glimmer can exchange projects with Glimmer for the web.

### Importing

Open an `.aips` file with **File › Open…** or from Finder. It opens as a new, untitled document. Layers, masks, layer effects, editable text, vector paths, guides and the grid come across.

### Exporting

Choose **File › Export Web Project (.aips)…** and pick a place. The web app has no fill layers, perspective transforms or smart filters, so those layers are written as plain pixels. Shapes are fill layers in Glimmer, so they become pixels too. Pass-through groups become normal groups. The web app has one style per text layer, so text with single words styled differently is written as pixels, and so is rotated or skewed text. The web app doesn't have Vivid Light, Linear Light, Pin Light, Hard Mix, Subtract or Divide, so those layers get its nearest mode (Hard Light for the four lights, Difference for Subtract, Color Dodge for Divide) and may look different there. Everything else keeps its settings.

## Exporting images

### The Export sheet

Choose **File › Export…** (⌥⇧⌘W), or click **Export** in the chrome bar. Set the options, click **Export…**, and choose a name and place. The save sheet suggests the document's name (without characters a file name can't have, and without a leading dot, so it never becomes a hidden file), and opens in the folder you last exported to (images, Photoshop files and web projects each remember their own). Size fields take effect as you type; ↑ and ↓ change them by 1, with ⇧ by 10. When the file is written, a notice says so, with **Show in Finder**.

| Option | What it does |
| --- | --- |
| Format | PNG, JPEG, HEIC, TIFF or WebP. |
| Bit depth | Shown for formats that store more than 8 bits. PNG: 8-bit or 16-bit. TIFF: 8-bit, 16-bit or 32-bit float (linear). 32-bit float keeps the colors in linear light, including values brighter than white. JPEG, HEIC and WebP are always 8-bit. |
| Quality | JPEG, HEIC and WebP, from 10 % to 100 %. WebP is lossless at 100 % and lossy below. |
| Limit longest side | Scales the image down so its longer side is at most the number of pixels you enter. It starts at 2048 px. Smaller images are not enlarged. |
| Limit file size | JPEG, HEIC and WebP. Enter a maximum in kB (it starts at 500 kB). Glimmer finds the best quality that fits, and scales the image down only if it must. |
| Color profile | sRGB or Display P3. |
| Size | Shows the pixel size of the exported image. |

JPEG has no transparency. Transparent areas are flattened onto white, and the sheet tells you so.

Export flattens the image as you see it on screen, with adjustment layers and layer styles applied. Your document keeps its layers. When the export finishes, a message at the top of the window shows the file name and size. The sheet remembers your settings for the window until you close it.

### Export PNG…

**File › Export PNG…** skips the sheet. It asks only for a name and place, and saves a full-size, 8-bit sRGB PNG with transparency.

### Export for Web…

**File › Export for Web…** opens the Export sheet with settings for the web:

- JPEG at 85 % quality;
- sRGB;
- longest side 2048 px;
- at most 500 kB.

![The Export sheet set up for the web: JPEG, quality 85 %, longest side 2048 px and a 500 kB file-size limit](../screens/export-for-web.webp)

You can change any of the settings before you click **Export…**. The settings stay in the sheet for your next export from that window.

## Batch Process

**File › Batch Process…** applies one recipe to many images and saves the results in a folder. Your originals are not changed.

### Adding images

Drop images or folders onto the list, or click **Add Images…**. Select a file and press Space to see it in Quick Look. To take a file off the list, Control-click it and choose **Remove from List**, or select it and press ⌫; the file itself stays where it is. Batch Process remembers the recipe, the format and quality, the suffix and the folder for the next time. When **Process** can't start yet, the sheet says why beside it. For a folder, Glimmer adds the images directly inside it, sorted by name. It does not look in subfolders. You can add `.glimmer` documents too. The same file is never added twice. Click **Clear** to empty the list.

### Rating photos

Before you process, you can let Glimmer pick the best photos. Click **Rate Photos**. Glimmer scores each photo on your Mac for how good it looks and how sharp it is. Nothing is uploaded. **Stop** ends a long rating; what is rated so far stays. A file Glimmer can't read is marked **Can't read**; **Rate Photos** tries it again, and **Keep** leaves it in the list.

![The Batch Process sheet with a list of rated photos, showing star ratings and Blurry and Document badges](../screens/batch-rating.webp)

Each row then shows:

- one to five stars;
- a **Blurry** badge if the photo is out of focus or shaken;
- a **Document** badge for screenshots, receipts, documents and other pictures taken to keep information.

Hover over the stars to see the scores behind them. Blurry photos lose stars. Flat graphics and screenshots are never called blurry. The bar shows how many blurry photos there are.

When every photo is rated:

- **Best First** sorts the list from best to worst.
- The **Keep** menu removes photos from the list:
  - **Without Blurry Photos**
  - **Without Documents and Screenshots**
  - **4 Stars and Up**
  - **Best Half**
  - **Best Quarter**

These choices only change the list. They never delete files.

### Recipe

Choose what to do to every image under **Apply**:

| Recipe | What it does |
| --- | --- |
| Auto Enhance | Analyzes each photo on your Mac and corrects its tone and color, as **Image › Auto Enhance** does. This is the default. |
| Remove Background | Finds the subject on your Mac and masks out the background. |
| Nothing (convert only) | Changes only the format, size or quality. |
| Presets | Any of the looks: Cinematic Teal & Orange, Vintage Film, B&W Noir, HDR Pop, Golden Hour, Cool Cyberpunk, Matte Fade, Bleach Bypass, Cross Process, Dreamy Soft. |
| Saved actions | Actions you saved from the assistant, if you have any. Steps that need the window or a paid AI job are skipped in a batch. |

If you pick Remove Background with JPEG, the sheet warns you that the background turns white. Choose PNG, HEIC or WebP to keep the transparency.

### Output

| Option | What it does |
| --- | --- |
| Format | PNG, JPEG, HEIC, TIFF or WebP. JPEG is the default. Batch output is 8-bit sRGB. |
| Quality | JPEG, HEIC and WebP. |
| Limit longest side, Limit file size | The same limits as in the Export sheet. |
| Save to | Click **Choose…** to pick the folder for the results, or drop a folder from the Finder on the row. You can create a new folder in the panel. |
| Name suffix | Text added to each file name, for example "-edited". Leave it empty to keep the original names. |

Each result is named after its original, plus the suffix and the new extension. If a file with that name already exists, Glimmer adds a number ("Beach 2.jpg") instead of replacing it.

### Running the batch

Click **Process N Images**. The button is available once you have images and a folder. Glimmer works through the images one at a time and shows the progress. A check in a circle marks each finished image. Images that fail get the error sign, a cross in a square, and the reason is listed below the progress bar. Click **Stop** to cancel. When the batch is done, **Show in Finder** shows the new files.
