# AI with OpenRouter

Glimmer's generative tools, such as Generate, Generative Fill and Expand, use AI models in the cloud. Glimmer reaches them through OpenRouter, a service that gives access to many AI models with one account, unless you choose another service (see [Other services](#other-services)). You use your own key and pay the service directly for what you use. Glimmer has no account, subscription or server of its own in between.

Everything in [On-device intelligence](10-on-device-intelligence.md) works without a key and costs nothing.

## Your OpenRouter key

1. Create a key at [openrouter.ai/keys](https://openrouter.ai/keys).
2. Open **Glimmer › Settings › AI**.
3. Paste the key into **API key** and click **Save**.
4. Click **Test Key** to check it. Glimmer shows **Valid**, and if the key has a spending limit, how much is left.

Glimmer stores the key in your keychain. It only sends the key to openrouter.ai. To stop using it, click **Remove**.

While a service you have chosen has no key, the AI panel shows a banner that names it, such as **Add your OpenRouter key** or **Add your fal.ai key**, with a button that opens Settings. It goes away as soon as the chosen services have their keys. A server on your Mac needs no key and is never named.

### Models

Under **Models** in the same tab you choose which OpenRouter models Glimmer calls:

- **Image model** makes and edits pictures. The default is `google/gemini-3-pro-image`.
- **Text model** plans the assistant's edits, checks results, suggests edits and finds distractions. The default is `google/gemini-3.5-flash`.

Type any OpenRouter model id to use another model. **Restore Defaults** puts both back.

## Other services

The Assistant, its suggestions and Find Distractions send text (and a small picture of your document) to a language model. By default that is OpenRouter too. In **Glimmer › Settings › AI**, under **Text (the Assistant)**, you can choose another service for it. Under **Pictures** you can choose another service for making and editing pictures; the first time, Glimmer shows what is sent to it and asks.

The table lists every service Glimmer can use. Where the notes say a service is built from its documentation and not yet tried with a real call, that is meant literally: nobody has yet sent it a request from Glimmer. If such a service answers with an error, Glimmer shows the error as it came.

<!-- providers:begin (generated from the app's list of services by scripts/export-agents-guide.sh; don't edit by hand) -->
| Service | Used for | Key | Where your data is processed | Notes |
|---|---|---|---|---|
| OpenRouter | text (the Assistant), images | your own, in **Settings › AI** | see the service's terms |  |
| OpenAI | text (the Assistant), images | your own, in **Settings › AI** | see the service's terms | Built from OpenAI's documentation; not yet tried with a real call. |
| Anthropic | text (the Assistant) | your own, in **Settings › AI** | see the service's terms | Built from Anthropic's documentation; not yet tried with a real call. |
| xAI | text (the Assistant) | your own, in **Settings › AI** | see the service's terms | Built from xAI's documentation; not yet tried with a real call. |
| Google | text (the Assistant), images | your own, in **Settings › AI** | see the service's terms | Built from Google's documentation; not yet tried with a real call. For professional or business use, and for people who are 18 or older. Google's rules restrict pictures of recognizable people. |
| Berget | text (the Assistant) | your own, in **Settings › AI** | Stockholm, Sweden | Berget AI runs open models in Stockholm. Its terms say it never stores the content of prompts or answers. |
| Grunden | text (the Assistant) | your own, in **Settings › AI** | Sweden | Built from Grunden's documentation; not yet tried with a real call. Grunden AI runs open models in Sweden and says all processing happens there. |
| fal.ai | images | your own, in **Settings › AI** | see the service's terms | Built from fal.ai's documentation; not yet tried with a real call. fal keeps what you send in its request history for 90 days by default. Glimmer sends your pictures inside the request and gets the result back the same way, so nothing is placed on fal's file storage, which is public by default. |
| Hedra | images | your own, in **Settings › AI** | see the service's terms | Built from Hedra's documentation; not yet tried with a real call. Upload only pictures of yourself: Hedra's rules forbid media of other people. Hedra gets a license to what you make with it. Your pictures are uploaded to Hedra for the job; the upload expires after an hour. |
| Ollama | text (the Assistant) | none (shown only while it is running on your Mac) | This Mac | Runs on this Mac with Ollama: nothing is sent anywhere and nothing is billed. Slower than a cloud model; an answer can take up to a minute on a busy Mac. |
<!-- providers:end -->

For a service other than OpenRouter:

1. Choose it under **Service**.
2. Paste your key from that service and click **Save**. Each service has its own key, stored in your keychain and sent only to that service.
3. Choose a **Model**. The list comes from the service itself each time, so it only offers models the service has now. If a model you chose earlier is gone, Glimmer says so.

Under the model, Glimmer shows what the service's own list says: its price per million tokens when the list has prices, with when Glimmer read it (otherwise "Billed by … at their rates"), and two warnings when they apply. A model without tool calls can't be used by the Assistant, which works by calling Glimmer's tools. A model that can't take pictures makes the Assistant plan without looking at the document, and suggestions and Find Distractions won't work with it.

The first time a request is about to go to a service, Glimmer tells you which service it is, what is sent (what you typed, the list of Glimmer's operations, a description of your document and, when the model takes pictures, a small picture of it), where the service says it processes it, and that it is billed to your key. Choose **Send** or **Not Now**. You can read the same text again under **What is sent to …** in the settings. Glimmer asks once per service, not for every request.

Suggest Edits and Find Distractions need a model that can look at pictures. With a model that can't, Glimmer doesn't send the request and says why, with a button to the settings.

### A model on your own Mac (Ollama)

If you run [Ollama](https://ollama.com) on your Mac, the Assistant can use a model there instead of a service. Nothing is sent anywhere, no key is needed and nothing is billed.

**Ollama (on this Mac)** appears under **Service** only while Ollama is running. Under **Model**, Glimmer lists the installed models that can call tools, which the Assistant needs. Glimmer has tried one of them, `qwen3:8b`, with its own test of eighteen everyday requests and questions in English and Swedish; it is listed by its name. Any other installed model is marked **not evaluated with Glimmer**: you can choose it, but Glimmer has not tried it.

What to expect, plainly:

- It is slower than a service. An answer usually takes a few seconds, and can take up to a minute on a busy Mac.
- The model takes memory, about 6 GB for `qwen3:8b`, and Ollama keeps it loaded for some minutes after the last answer (that timing is Ollama's own setting). On a Mac with 16 GB, other work and Glimmer's on-device features can get slower meanwhile.
- It gets Glimmer's eighteen test requests right, in English and in Swedish. Outside them a small model misses more often than a service does. If a plan calls a tool that doesn't exist, Glimmer drops that step and tells you.
- `qwen3:8b` can't take pictures, so the Assistant plans without looking at the document, and Suggest Edits and Find Distractions are not offered with it.
- Local models get a shorter list of Glimmer's operations (the everyday ones), because a long list makes small models lose their way. For anything outside it, use a service or do it by hand.

Berget and Grunden are Swedish services that run open models in Sweden. Berget has been tried with Glimmer's own test of eighteen everyday requests in English and Swedish (November 2026, all eighteen right with the model tried). Grunden's support is built from its documentation and has not been tried with a real call yet. If a service answers with an error, Glimmer shows the error as it came, with its status code.

## What costs money

A feature costs money when it sends a request to a service: OpenRouter, or the service you chose under **Pictures** or **Text (the Assistant)**. The price depends on the model you have chosen and on the service's pricing. The service bills it to your account.

| Costs money (a service) | Free (on this Mac) |
|---|---|
| Generate | Match Color |
| Edit Image with Prompt | Presets |
| Generative Fill and Remove Object | Lens Blur |
| Expand | Upscale with Real-ESRGAN or Lanczos |
| Relight | Everything in the On This Mac section |
| Remove Reflections | Opening the AI panel, browsing, settings |
| Harmonize | |
| Upscale with **Add AI detail** | |
| Find Distractions | |
| The assistant's planning, quality check and Suggest Edits | |

Requests that the assistant handles on your Mac, with Apple Intelligence or with a model in Ollama, cost nothing. See [The assistant and the command palette](12-assistant-and-command-palette.md).

### The price is not known in advance

Glimmer cannot tell you what a picture will cost before it is made. No picture service states the price of one job in a form Glimmer can read: OpenRouter reports the charge in its answer afterwards, and the other services' answers carry no cost at all. Glimmer never shows an estimate in place of a price.

So every panel that makes a picture, and every assistant plan with a paid step, shows the line **Price not known in advance**. The first time you use a service, a tick box stands under that line: **<service> does not state a price in advance; I know**. Until you tick it, the button that starts the job is gray. You tick it once per service. It is kept in **Glimmer › Settings › AI**, under **Pictures**, where you can untick it to be asked again.

Even then, every paid picture job asks before it starts, wherever you start it: a panel's button, the selection bar's **Fill** and **Remove**, **Remove Object** in a menu, the omnibar or the command palette, or **Run** on an assistant plan. The question names the job and the service, says that the price is not known in advance and why, and links to the service's prices; the job runs only when you click **Run** there. Requests to the text model (the assistant's messages, suggestions, Find Distractions and the quality check) don't ask each time; they keep the once-per-service question above.

The Generate and Remove buttons in the bar under a selection have no room for the line: they stay gray until the tick is made, and their tooltips say why.

The assistant's own requests (planning, Suggest Edits, the quality check, Find Distractions) cost money too when the text service is not on your Mac. For those, Glimmer goes by the service's own model list:

- When the list states a price for the model you chose, the Assistant shows it under its text field with where it comes from and when it was read, as in **Berget's list, read 17 Nov 2026 at 09:12: €0.25 in, €0.50 out per million tokens.** That is a rate, not the cost of one request. Settings › AI reads the list when you open it or click **Refresh**.
- When Glimmer has read no price for the chosen model, the line says **Price not known in advance**, and the first request asks once for that service: **I Know, Send** or **Not Now**. Your answer is kept in **Glimmer › Settings › AI**, under the text service, where you can untick it.

## The AI panel

The AI panel is a tab in the inspector. Each section opens when you choose its command in the **AI** menu, and you can also open and close sections by clicking their titles.

![The AI panel in the inspector, with its sections for the assistant and the generative tools](../screens/ai-panel.webp)

Every result lands as a new layer, a new document, a mask or a selection. Glimmer never paints over your original pixels, and each result is one undo step.

Images sent to the image model are scaled down to at most 2,048 pixels on the long side. Glimmer scales the answer back to fit your document.

### Generate

**AI › Generate Image…** creates a picture from a description.

- Type a description, for example "A lighthouse at dusk, film photo".
- **Avoid (optional)**: things you don't want in the picture.
- **Size**: **Document** (the size of your canvas), **Square** (1024 × 1024), **Portrait** (832 × 1216) or **Landscape** (1216 × 832). Glimmer asks the model for this size.

Click **Generate Layer**. The picture lands as a new layer named **Generated**, centered and scaled down to fit inside the document if it is larger.

### Edit Image with Prompt

**AI › Edit Image with Prompt…** opens the Assistant section. Describe a change to the content of the photo, such as "make it snowy" or "change the car to red". The assistant plans an AI edit step for it. That step sends the whole visible image to the image model and adds the edited version as a new layer named **Edited**, at the size of your document.

### Generative Fill and Remove Object

**AI › Generative Fill…** works on the current selection. Make a selection first, for example with the marquee (M) or **Select › Subject**.

Choose a **Mode**:

- **Fill** replaces the selected area. Describe what should appear there, or leave the field empty to make the area blend in with its surroundings. Click **Reference Image…** to pick a picture of an object to insert, or drop an image file from the Finder on that row. Glimmer then asks the model to put that object into the selection, adapted to the scene's scale, perspective and light. Click the clear button next to the file name to drop the reference.
- **Remove** erases what's in the selection and rebuilds the background behind it. You can describe what to remove or what should be behind it, but you don't have to.

Click **Fill Selection** or **Remove Object**.

Glimmer sends the selected area plus some surrounding context. It matches the colors of the result to the untouched pixels around it and softens the edge. The new layer, **Generative Fill** or **Removed**, only shows the selected area.

**AI › Remove Object** runs Remove right away on the current selection, without the panel.

For a small thing on an even or textured background, **Edit › Heal Selection** fills the area from its surroundings on your Mac, free and without a key. See [Heal Selection](06-painting-and-retouching.md#heal-selection).

When you have a selection, the action bar next to it offers the same two things: type in **Describe what to add here…** and click **Generate** to fill, or click **Remove** with the field empty.

### Expand

**AI › Expand…** makes the canvas bigger and fills the new area with a continuation of the scene.

- **Grow**: **Evenly** adds the same margin on all sides, at **125 %**, **150 %** or **200 %** of the current size. **Per Side** lets you type the number of pixels to add at the top, bottom, left and right.
- **What's beyond the edges? (optional)**: describe what the new area should show.

The panel shows the new size. Click **Expand Canvas**. Glimmer grows the canvas, moves all your layers to keep their place, and adds the expanded image as a new layer named **Expanded** on top. The original area is kept as it was.

### Match Color

**AI › Match Color…** gives the active layer the color grade of a reference image. It runs on your Mac and costs nothing.

1. Select a pixel layer or a smart object.
2. Set **Strength**.
3. Click **Choose Reference…** and pick an image, or drop an image on the section.

The result is a new layer named after the original with "(matched)" added.

### Relight

**AI › Relight…** changes the lighting of the whole visible image while keeping its content.

- **Light from**: Left, Right, Top, Bottom, Front or Behind.
- **Light color**: warm colors give golden light, blue colors give daylight.
- **Intensity**: low values give a subtle change, high values dramatic, high-contrast light.
- **Environment (optional)**: describe a setting to light the scene for, for example "a neon-lit street".

Click **Relight**. The result is a new layer, for example **Relit (left)**.

### Clean Up and Find Distractions

**AI › Find Distractions…** opens the **Clean Up** section. Click **Find Distractions**. The text model looks at the image and lists things a retoucher would usually remove: photobombers, litter, signs, cables and dust spots, among others.

Each item shows a short label, how much it disturbs in words (**disturbs a lot**, **disturbs** or **disturbs a little**) and the reason. For each one you can:

- **Select** it, to refine the selection or use another tool.
- **Remove** it. This runs Remove Object on its area.
- Dismiss it with the × button.

**Remove All** removes every listed item in one go. Finding distractions is one request to the text model. Each Remove, and Remove All, is one request to the image model.

### Remove Reflections

**AI › Remove Reflections…** removes glare and reflections from glass, water and screens. If you have a selection, Glimmer works inside it. Otherwise it works on the whole image.

Set **Strength**: low values only knock back the strongest hotspots, high values remove reflections completely. Click **Remove Reflections**. The result is a new layer named **Reflections Removed**.

### Harmonize

**AI › Harmonize Layer…** helps a pasted-in subject sit naturally in the scene below it. Select the pasted layer, set **Strength** and click **Harmonize Layer**. Glimmer relights and color-grades the layer to match its surroundings and can add a soft contact shadow.

The result is a new layer named after the original with "(harmonized)" added. Glimmer hides the original layer, so you can switch back. The result keeps the original layer's shape.

### Upscale

**AI › Upscale…** opens the Upscale section. Upscaling with Real-ESRGAN or Lanczos runs on your Mac and is free. See [Upscaling with Real-ESRGAN](10-on-device-intelligence.md#upscaling-with-real-esrgan).

Turn on **Add AI detail** for an extra pass with the image model after the upscale. Set **Creativity**: low values only sharpen edges and textures, high values add more fine detail. Glimmer splits the image into tiles of 1,024 pixels and sends each tile as a separate request, so the cost grows with the size of the result. The panel shows how many tiles it will send, with the warning sign when there are more than 16. **Add AI detail** works for results up to 8,192 pixels on the long side.

The result opens as a new document.

### Presets

**AI › Presets…** shows Glimmer's ten photo looks, from Cinematic Teal & Orange to Dreamy Soft. Hover over a preset to read what it does, and click it to apply it. Presets run on your Mac and cost nothing.

A preset adds a group of adjustment layers above the active layer. Some presets also include filters such as grain, clarity or a vignette. Those are applied to the active pixel layer. If the active layer isn't a pixel layer, Glimmer applies the adjustments and tells you to select a pixel layer and apply the preset again to include the filters.

## Activity: the jobs list

The bottom of the AI panel shows **Activity**, a list of the jobs in this window, newest first. On-device jobs such as Remove Background and Lens Blur appear there too.

- A running job shows a spinner and a stop button. Click the stop button to cancel the job. Nothing is added to your document.
- A finished job shows a check in a circle. A failed job shows the error sign, a cross in a square, and the reason. A canceled job shows a cross.
- A job that cost money shows its cost in US dollars, as OpenRouter reported it.
- A finished paid job that added a layer has an **Add Again** button (two squares). It puts the result back as a new layer, without sending or paying anything, also after you have undone it and gone on editing. The result is kept while the job is in the list.
- The heading shows the total cost of this window's jobs. A finished paid job whose service reported no cost is not in that sum; the heading counts such jobs beside it, as in **2 without a price**. What they cost stands on the service's own usage page.
- A paid job that failed after the request had been sent is counted there too, and its row says **May have been charged**: the service may have billed it, and Glimmer cannot know.
- A failed job has **Try Again**, which runs it again with the same choices. A paid job asks about the price again first.
- Clicking a button again while the same job is still running doesn't start it twice; a notice says it is already running.
- **Clear** removes finished, failed and canceled jobs from the list.

The list keeps the 30 most recent jobs.

Choosing a section from the AI menu, or pressing its shortcut, puts the cursor in that section's text field. In the Generate, Fill and Expand fields, Return runs the job, as in the assistant's field (a paid job still asks first; Option-Return starts a new line). What you type in the AI panel's fields (the assistant, Generate, Fill, Expand, Relight) and in the selection bar stays while the window is open: switching the side panel to Layers, closing it, or deselecting doesn't lose it. A prompt in the selection bar is cleared once the job starts, not while the price question is still open.

The assistant's planning, its quality check and Suggest Edits also call the text model and are billed by the text service, but they are not listed in Activity.

## Result cache

Glimmer keeps every image the image model returns in a cache folder on your Mac. If an edit sends exactly the same request again (the same model, the same instructions and the same input images), Glimmer uses the saved result instead of calling the service. That costs nothing, and Activity shows no cost for it.

Generate is the exception: every run starts from a new random seed, so running it again with the same description gives you a new picture.

The cache is in the app's Caches folder, in a folder named `AIResults`. Text-model requests, such as Find Distractions or the assistant, are not cached.
