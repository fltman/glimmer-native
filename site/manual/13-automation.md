# Automation

Glimmer can edit images without you clicking through each one. You can use its actions in the Shortcuts app and with Siri, replay a saved assistant action on many photos, run a batch over a folder, or let an AI agent on your Mac drive the app through a local API.

## Shortcuts and Siri

Glimmer adds six actions to the Shortcuts app. They all run in the background: no Glimmer window opens. Each one takes an image file and returns a new image file, so you can chain them with other actions, for example to repeat one over every file in a folder. Your original file is not changed.

Where an action has a **Format** parameter, you can choose PNG, JPEG, HEIC, TIFF or WebP.

### Auto Enhance Image

Corrects tone and color on your Mac, like **Image › Auto Enhance**.

- **Image**: the photo to correct.
- **Format**: the output format. JPEG by default.

If the image needs nothing, you get it back unchanged in the chosen format.

Siri phrases: "Auto enhance a photo with Glimmer", "Fix a photo with Glimmer".

### Remove Background

Cuts the main subject out of an image on your Mac and returns a PNG with a transparent background. The file name gets " cutout" added.

- **Image**: the photo to cut out.

Siri phrases: "Remove the background with Glimmer", "Cut out an image with Glimmer".

### Apply Glimmer Preset

Applies one of Glimmer's photo looks to an image. The file name gets the preset's name added.

- **Image**: the photo.
- **Preset**: one of Glimmer's presets.
- **Format**: JPEG by default.

Siri phrases: "Apply a Glimmer preset", "Apply *preset* in Glimmer", for example "Apply Golden Hour in Glimmer".

### Apply Glimmer Filter

Runs one filter, with its default settings, on an image.

- **Image**: the photo.
- **Filter**: Gaussian Blur, Lens Blur, Motion Blur, Sharpen, Unsharp Mask, Clarity, Add Noise, Pixelate, Find Edges, Emboss, Oil Paint, Halftone, Vignette or Chromatic Aberration. Vignette by default.
- **Format**: JPEG by default.

Siri phrase: "Apply a Glimmer filter".

### Run Glimmer Action

Runs an action you saved from the assistant on an image. See [Saving a plan as an action](12-assistant-and-command-palette.md#saving-a-plan-as-an-action).

- **Image**: the photo.
- **Action**: one of your saved actions.
- **Format**: JPEG by default.

Siri phrase: "Run a Glimmer action".

### Export Glimmer Document

Flattens a Glimmer document, or converts an image, to another format.

- **Document**: a `.glimmer` document or an image.
- **Format**: PNG by default.

Siri phrase: "Export with Glimmer".

## Saved actions without the window

When you save a plan as an action, you can run it in the editor, from Shortcuts with **Run Glimmer Action**, and in Batch Process. Outside the editor there is no window, no selection and no OpenRouter call, so only some steps can run.

These steps run in Shortcuts and in a batch:

- adjustment layers,
- filters, applied to the topmost visible pixel layer,
- presets,
- layer styles, applied to the topmost visible pixel layer,
- text layers (black, unless the step sets a color),
- Auto Enhance and Auto Color,
- Remove Background,
- choosing a layer by name.

Steps that only matter in the window are skipped: select all, deselect, setting the foreground color and adding an empty layer.

Any other step stops the action with an error saying that it needs the Glimmer window or a paid AI job. That includes the smart selections (subject, people, sky), inverting or feathering a selection, filling with a color, menu commands, upscaling, and every step that calls OpenRouter. To use such an action, run it in the editor instead.

## Batch Process

**File › Batch Process…** applies one recipe to many images and writes the results to a folder. The recipe can be Auto Enhance, Remove Background, a preset, one of your saved actions, or nothing (to convert only). Batch Process uses the same code as the Shortcuts actions, so saved actions follow the rules in the previous section. It can also rate your photos on your Mac to help you pick the best ones.

For the details, see [Batch Process](02-documents-and-files.md#batch-process) in Documents and Files.

## The local agent API

Glimmer runs a small web server on your Mac that AI agents, such as Claude, can use to drive the app. Through it, an agent can open images as new documents, see the open documents and their layers, apply editing steps, undo and redo, and export the result. Edits happen in the windows you have open, so you can watch them and undo them.

### Getting started

When Glimmer starts, it shows a window with the heading **For your agent**. It says: "Paste this into Claude or another AI agent. It fetches the guide from Glimmer on this Mac and can then open, edit and export images in your open windows." Below it is a line of text such as:

> Learn all about Glimmer and how to interact with it: fetch and follow this guide http://127.0.0.1:9001/glimmer

Click **Copy** (⇧⌘C) and paste the line into your agent. The agent reads the guide, which explains the API and lists every editing step it can use.

Turn off **Show at launch** to stop the window from appearing. To open it again, choose **Help › Agent Access…**. The first time you start Glimmer, the Welcome window appears instead.

### Using your own agent

Glimmer has no coding agent built in. You bring your own: any agent that runs on your Mac and can make web requests to 127.0.0.1 works, for example Claude Code or Codex in a terminal. Start Glimmer, start your agent, and paste the line from the **For your agent** window. Nothing has to be installed or signed in to in Glimmer for this.

What the agent costs is between you and the service you run it with; Glimmer isn't part of that and never sees that account. What Glimmer does on your Mac for the agent is free. The steps that use Glimmer's own paid AI features are refused unless the agent's request explicitly allows paid steps and you have saved a key in **Settings › AI** (see Security below).

### Address and port

The server listens on 127.0.0.1, port 9001. If that port is taken, it uses the first free port from 9101 to 9119. The line in the **For your agent** window always shows the address Glimmer is using. If all those ports are taken, the window says so.

### Security

The API is built so that only programs on your own Mac can use it, and only on purpose:

- It listens on 127.0.0.1 only. Other computers on your network can't reach it.
- It only answers requests addressed to 127.0.0.1 or localhost.
- It refuses requests from web pages. A web page you visit can't use it.
- Every request that changes something must carry the header `X-Glimmer-Agent: 1`.
- Steps that cost money go to the picture service chosen in Settings (OpenRouter unless you chose another). They are refused unless the request explicitly allows paid steps and also says that it accepts a price that is not known in advance, and a key for that service is saved in Glimmer.
- The API never reads or writes files by path. Images travel in the requests and responses.

Each request with editing steps is one undo step. History and the Edit menu name it by its first step and by who asked: **Add Text · Agent**, or **Add Text and 2 More · Flimmer** when a sibling app sent three steps.

A request is checked whole before anything runs. A value outside its range is refused with the range it may have, and nothing is applied. That includes the settings inside a step, such as an adjustment's sliders: a model that sends Photoshop's −100…100 for a −1…1 slider gets the reason back instead of a black photo. A new adjustment layer that an agent adds while there is a selection is masked to the selection, as in the window, but the selection stays for the steps after it.

### Requests from Flimmer, Jämmer and Drömmer

Glimmer's sibling apps, Flimmer (video), Jämmer (sound) and Drömmer (presentations), use the same API. Their assistants can ask Glimmer for the same editing steps an agent can use, open an image as a new document, and get the result back. When a sibling changes a document, Glimmer shows **Requested by Flimmer** (or Jämmer, or Drömmer) over the canvas for a few seconds, so you know where the change came from. You can undo it like any other edit. The siblings get no extra rights: they follow the same rules as any agent, and paid steps run only if you already confirmed the cost in the app that asked.

### Transforming layers

An agent (or the assistant) can move, scale, rotate, skew or distort a layer or a group with the `transform_layer` step, the same as Free Transform. Text stays editable for scale, rotation and skew. Corners (distort or perspective) would turn text into pixels, so Glimmer refuses them unless the request explicitly allows it, the way it asks you first in the window. Layer masks follow the transform, as in the window. Each transform is one undo step.

### Combining images, cropping and resizing

An agent can build a picture from several images. It opens the first image as a document and sends each further image to that document, where it lands as a new layer above the active one, fitted to the canvas. An image that is already open as a document of its own can be added the same way, by naming that document. From there the usual steps apply: `transform_layer` places it, `remove_background` cuts it out, and `set_layer` changes its opacity, blend mode, visibility or name.

Four steps change the canvas and the selection by numbers:

- `crop` cuts the canvas to a rectangle, to the selection, or to the largest centered box of a shape such as 16:9. By default the pixels outside are kept, as when **Delete cropped pixels** is off in the Crop tool.
- `resize_canvas` adds room around the image, or takes it away, without scaling it, the same as **Image › Canvas Size…**. It can also make the smallest canvas of a shape such as 16:9 that holds the whole image, and fill the new room with a color.
- `resize_image` resamples the whole image, the same as **Image › Image Size…**.
- `select_rect` selects a rectangle or an ellipse, and can add to or take away from the selection there is.

Each of these is one undo step. If a request can't be done, for example a crop to a selection when nothing is selected, Glimmer refuses it and says why, and the document is left as it was.

### Styling words

The `style_text` step gives words in a text layer their own font, boldness, size or color, the same as selecting them while editing and changing the options bar. The agent names the words (every occurrence, or only the first), and the reply says how many it found and where. The text stays editable, and each step is one undo step.

### Everything the window does

The aim is that an agent can do whatever the menus and panels do. Painting with brushes is left out. Besides the steps above:

- `expand_selection` and `contract_selection` grow or shrink the selection, the same as **Select › Expand…** and **Contract…**.
- `load_channel` selects by the red, green, blue or alpha channel, or by brightness, the same as **Load as Selection** in the Channels panel.
- `update_adjustment` changes an adjustment layer that is already there, the same as its Properties panel. Only the settings it names change. Glimmer tells the agent each adjustment layer's settings when it asks about the document.
- `set_text` replaces the words of a text layer and keeps its font, size, color and place. Words that had a style of their own lose it, and the layer's name follows the new words, as when you type.
- `clear_selection` erases the pixels inside the selection, the same as pressing ⌫ on the canvas, and `set_background` sets the background color next to `set_foreground`, so an agent can do what **Swap Colors** and **Default Colors** do.
- `fill_pattern` fills the selection with a pattern, the same as **Edit › Fill with Pattern**, without changing the pattern in your options bar.
- `add_fill_layer` adds a solid color, gradient or pattern fill layer, the same as **Layer › New Fill Layer**. A gradient can run between two points, as a drag of the Gradient tool does.
- `add_shape` draws a rectangle, rounded rectangle, ellipse or line, the same as the Shape tool: a color layer with the shape as its mask, with an outline if asked for.
- `match_color` gives the active layer the colors of another open document, the same as **Match Color…** in the AI panel. It runs on your Mac and costs nothing.
- `lens_blur` blurs the image by depth, the same as **Lens Blur** in the AI panel, on your Mac. It needs the Depth Anything model; if that isn't downloaded, the agent is told so and nothing is downloaded for it.
- `read_text` reads the text in the image, the same as **Edit › Copy Text in Image**, but gives the words to the agent instead of putting them on your clipboard.
- The Paths panel's buttons are steps too: `add_path` makes a path from points as the Pen tool does, and `fill_path`, `stroke_path`, `path_to_selection`, `rename_path`, `delete_path` and `type_on_path` do what the panel does with it.
- `expand_canvas`, `relight`, `remove_reflections` and `harmonize` do what **Expand**, **Relight**, **Remove Reflections** and **Harmonize Layer** do in the AI panel. They are paid, so they run only when the agent's request says it may spend money (`allowPaid`), the picture service has a key saved in Glimmer, and either the price is known or the request accepts that it isn't. Otherwise nothing is sent.
- An agent can also export a web project (.aips) for Glimmer for the web, the same as **File › Export Web Project (.aips)…**.

Each is one undo step, and a step that can't be done is refused with the reason, leaving the document as it was.

### Cover art for podcasts

An agent, or Flimmer when it asks Glimmer for an episode cover, can export the open image as podcast cover art: the middle square of the image at exactly 3000 × 3000 pixels (or 1400 × 1400), as JPEG or PNG, with no transparency, and under a file size you give. To meet the size limit Glimmer lowers only the JPEG quality, never the size; if 3000 pixels can't fit the limit and no size was asked for, it makes 1400. If the limit can't be met at all, the request fails and says how small the file can get. In the API this is the `podcast-cover` preset of the export request, described in the [Agent guide](../agents.html).

### Editing an image for Flimmer

Flimmer can hand you a picture to edit in Glimmer, such as a frame or a title card, and pick up the result when you save. The image opens in a new Glimmer window (or in the empty window Glimmer opened at launch, if you haven't touched it), Glimmer comes to the front, and the bar at the top says **For Flimmer – ⌘S saves back** next to the file name.

![A Glimmer window editing frame-0412.jpg, with "For Flimmer – ⌘S saves back" next to the file name at the top](../screens/linked-editing.webp)

- Edit as usual, with layers, adjustments and the assistant.
- Press ⌘S, or choose **File › Save Back to** *name* (it takes the place of Save in this window), to write the image back into the same file, in the same format (PNG stays PNG, JPEG stays JPEG). The layers are flattened in the file; Glimmer keeps them in the window. Flimmer sees the change and updates its copy.
- Choose **File › Save a Glimmer Copy…** (⇧⌘S) if you also want a layered `.glimmer` document, for example next to the image.
- Glimmer never saves the image on its own. Your work is kept by Glimmer after every step, in a place of its own, and never touches the file until you save back.
- **Quitting with edits that are not saved back asks nothing.** The edits are kept, and the next time Glimmer starts the window is back, still linked, with your layers. It says **Kept from last time: not saved back yet**, and Undo starts from there. This does not depend on the macOS setting for reopening windows.
- **If Glimmer stops on its own** (a crash, a power cut), the window comes back the same way and says **Brought back: not saved back yet**. At most the step that was under way is lost.
- **Closing the window** with edits that are not saved back asks, and says how many steps wait: **Save Back**, **Keep for Later**, **Discard** or **Cancel**. Keep for Later closes the window and keeps the edits; Discard moves the layered copy to the Trash and leaves the image itself as it is.
- **File › Linked Files Waiting…** lists what is kept and not open, with the app it is for, the file, how many steps wait, its age and how much room it takes. **Open** brings one back; **Discard…** asks once and moves it to the Trash.
- If the disk has no room to keep a step, the window says so once and **Latest steps not kept: disk full** stays at the top until there is room again. What was kept before is still kept; the steps since are only in the window until you save back.
- A linked window with nothing waiting follows the macOS setting like any other window: it comes back after Quit only if macOS reopens windows.
- If the image has been renamed or moved in the meantime, Glimmer follows it.
- If you send the picture from Flimmer again while edits of it are waiting, Glimmer shows those, with their layers, rather than opening the file afresh.
- If the image is gone when the window comes back, the bar says **Can't save back to Flimmer**, and ⌘S explains why instead of saving somewhere else. Your edit is still in the window: **File › Save a Glimmer Copy…** keeps it, and you can send the picture from Flimmer again.
- The same holds while Glimmer is running: if Flimmer removes the image, the bar changes to **Can't save back** within a couple of seconds, and ⌘S explains instead of failing. If the image comes back, or Flimmer puts a new file in its place, the window is linked again and ⌘S saves into it. If Flimmer hands the same image over again, you get the window you already have, with your edit in it.
- Closing the window after you have saved back asks nothing. Closing it with changes you haven't saved back asks whether to keep them as a Glimmer document.

Images you open yourself, from the Finder or with **File › Open…**, open as new documents as before.

### Asking Jämmer, Flimmer and Drömmer

Glimmer's assistant can ask its sibling apps for things too. When you ask the assistant something, Glimmer looks for Jämmer, Flimmer and Drömmer on your Mac. Every free operation a running sibling offers becomes something the assistant can use, alongside Glimmer's own steps. You don't set anything up. If a sibling isn't open, the assistant simply doesn't see its operations.

![A podcast cover in Glimmer: a mountain lake photo with "Episode 7" at the top and white waveform bars from Jämmer along the bottom, each on its own layer](../screens/waveform-cover.webp)

- **A waveform for a cover.** Ask, for example, "make a waveform of the sound in Jämmer for the cover". Glimmer fetches the waveform of the document in Jämmer and draws it as a new shape layer: bars (the default) or one smooth outline, in the foreground color, across the middle, top or bottom of the image. If Jämmer is still making the waveform, Glimmer asks again for a few seconds; if the sound is silent, or the waveform isn't ready in time, the assistant says so instead of drawing a flat line. It's a solid color layer with the waveform as its vector mask, so you can recolor it, move it, add a stroke or a shadow, and edit the shape with the pen. The whole request is one undo step.
- **Changes in the other app.** Ask for something in Jämmer, such as "add a short echo to the episode in Jämmer", and the assistant asks Jämmer to do it. The change happens in Jämmer's window, where you can undo it. Nothing changes in Glimmer.

When you name a document ("the episode called Interview"), the assistant uses that one; otherwise it picks the document in front. If the assistant needs Jämmer and it isn't running, Glimmer says **Jämmer is not running** and offers **Open Jämmer**. Glimmer never opens a sibling unless you click that button.

Glimmer never asks a sibling for anything that costs money, and the siblings get no extra rights from being asked by Glimmer. Everything stays on your Mac.

For the full API, see the [Agent guide](../agents.html).
