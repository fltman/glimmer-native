# Transform, crop and image

This chapter covers changing the size, angle and shape of a layer with Free Transform, cutting the canvas down with the Crop tool, and the commands in the Image menu that resize the image or its canvas and straighten, rotate and flip the whole image.

## Free Transform

Free Transform scales, rotates, moves and distorts the active layer. Choose **Image › Free Transform** (⌘T), or press T for the Free Transform tool.

It works on:

- **Pixel layers.** The layer's pixels are resampled when you apply the transform.
- **Text layers.** Scaling, rotating and skewing keep the text editable: the transform is stored with the text, and you can still change its words, font and color (the editor shows it turned like the text). Distort and perspective can't keep text editable, so when you apply one, Glimmer asks first, saying how many text layers would become pixels; **Cancel** keeps the box so you can change it. Undo brings the text back.
  ![A rotated text layer over a mountain lake, still editable text, with the Type tool's options bar at the top](../screens/rotated-text.webp)
- **Shape layers.** The vector shape is transformed, so edges stay sharp.
- **Smart objects.** Only the placement changes. The original pixels are kept, so you can transform again later without losing quality.

- **Groups.** Every pixel, text, shape and smart object layer inside the group is transformed together with one box, as one undo step: pixels are resampled, text stays editable (as above, with the same question for distort and perspective), shapes stay sharp and smart objects keep their original pixels. Adjustment layers and plain fill layers in the group are left as they are, since they have nothing to place. Layer masks inside the group, and the group's own mask, go through the same transform, so they stay in line with their layers.

Adjustment layers and plain fill layers on their own can't be transformed.

### The transform box

A box with eight handles appears around the layer's content.

| Action | Result |
| --- | --- |
| Drag inside the box | Moves the layer |
| Drag a corner handle | Scales in both directions, keeping the proportions |
| ⇧-drag a corner handle | Scales width and height separately |
| Drag an edge (anywhere along it) | Stretches in one direction; the opposite edge stays put |
| Drag anywhere outside the box | Rotates around the center of the box |
| ⇧-drag to rotate | Rotates in 15° steps |
| ⌘-drag a corner | Distorts: moves that corner on its own |

The pointer shows what a drag will do: a two-way arrow over a corner or an edge, a hand inside the box, and a turning arrow outside it. The handle under the pointer is drawn larger and filled. While you drag, a label in the middle of the box shows the size (W × H), how far the box has moved (Δ), or the angle. When the box reaches past the window's edge, or under the tools, the options bar or the floating side panel, its handles are drawn and grabbed just inside, where you can reach them. A click outside the box never applies the transform: press Return with the canvas active, click **Apply**, choose **Image › Apply Transform**, or choose another tool. Return in the W, H or ∠ field only takes the number. **Image › Cancel Transform** (or Esc on the canvas) puts the layer back. The Crop tool has **Image › Apply Crop** and **Image › Cancel Crop** in the same way. Once the layer is distorted, skewed or in perspective, a drag outside the box does nothing. While you rotate, the angle is shown in the middle of the box.

### Options bar

- **Mode**: **Scale & Rotate**, **Distort**, **Skew** or **Perspective**.
  - **Distort**: drag any corner anywhere. Drag an edge handle to move that whole edge.
  - **Skew**: drag an edge to slant it along its own direction.
  - **Perspective**: drag a corner, and the corner next to it on the same top or bottom edge moves the opposite way, as when you tilt a flat surface away from you.
- **W** and **H**: the width and height as a percentage of the original. Type a value to set it.
- **∠**: the rotation in degrees. Type a value to set it.
- **Cancel** and **Apply**.

The W, H and ∠ fields are only there while the box is still a rectangle. Once you distort, skew or use perspective, the box stays a free four-cornered shape. Glimmer won't let a corner cross over and fold the shape inside out.

### Applying and canceling

- Press Return or click **Apply** to apply.
- Press Esc or click **Cancel** to put the layer back.
- Click on the canvas well away from the box to apply.
- Choosing another tool also applies.

Each transform is one step in the history. After you apply or cancel, Glimmer switches to the Move tool.

## The Crop tool

The Crop tool trims the canvas to a rectangle, and can straighten the image at the same time. Choose **Image › Crop**, or press C.

![The Crop tool's box and grid over a coastal photo, with the Straighten slider and Delete cropped pixels in the options bar](../screens/crop-straighten.webp)

The crop box starts around the whole image. The area outside the box is darkened, and lines inside the box divide it in thirds. While you straighten, the grid gets finer to help you line things up.

### Drawing and adjusting the box

- **Drag on the image** to draw a new box. While the box still covers the whole image, dragging anywhere draws a new one.
- **Drag inside the box** to move it.
- **Drag a handle** on a corner or an edge to resize the box.
- **Drag outside the box** to draw a new one.
- **Click** outside the box without dragging to put the box back around the whole image.

Modifier keys while you drag:

- **⇧** makes a new box square. When you resize, it keeps the box's current proportions.
- **⌥** draws a new box from the center outward. When you resize, the opposite edge moves too, so the box stays centered.

With **View › Snap** on, the box snaps to the canvas edges, the canvas center, guides and the grid.

### Options bar

| Control | What it does |
| --- | --- |
| **Aspect** | Free, Original, 1:1, 4:3, 3:2, 16:9, 4:5 or 9:16. Picking a ratio fits the box to it around its center, and the box keeps that ratio as you resize it. Original is the image's own ratio. |
| **Suggest** | Moves the box to frame the subject at the current aspect ratio. See [Suggest Crop](#suggest-crop). |
| **Level** | Finds a tilted horizon and straightens the box to match. See [Auto Straighten](#auto-straighten). |
| **Straighten** | Rotates the box from −45° to 45° around its center. The box shrinks as needed so it stays inside the image. |
| Size | The size of the result in pixels. |
| **Delete cropped pixels** | On: pixels outside the box are thrown away. Off: they are kept outside the canvas, and you can move a layer to bring them back into view later. Glimmer remembers this setting. |
| **Cancel** | Leaves the image as it was. |
| **Crop** | Crops the image. |

Press Return to crop or Esc to cancel. Either way Glimmer switches to the Move tool.

### What cropping changes

Cropping changes the canvas size for every layer. Paths and guides move with the image, and the selection is removed.

A straightened crop (any angle other than 0°) rotates every layer into the new box. Pixels outside the box are always thrown away, whatever the Delete cropped pixels setting is, because they would no longer line up with the canvas. Text layers become pixel layers. Smart objects and gradient fills keep their settings and are rotated along.

## Suggest Crop

**Image › Suggest Crop** opens the Crop tool with a box that frames the image well. Glimmer analyzes the image on your Mac.

- **With faces in the image**, the box frames the people as head-and-shoulders shots, with the faces about a third of the way down.
- **Without faces**, the box frames the part of the image that draws the eye. With no aspect ratio chosen, it tightens around the subject at the image's own proportions, but never below 55 % of the image's width and height. With an aspect ratio that differs from the image's, it slides the largest box of that ratio over the subject.

If the whole image already frames the subject well, Glimmer tells you and leaves the box as it is. You can adjust the suggested box before you click **Crop**. Inside the Crop tool, the **Suggest** button does the same thing at the aspect ratio you have chosen.

## Trim Transparent Edges

**Image › Trim Transparent Edges** cuts the canvas down to what isn't transparent in the image, as Photoshop's Trim does when it is based on transparent pixels: a cut-out on a transparent canvas ends up with no empty border. What lies outside the new canvas is kept, as with the Crop tool when **Delete cropped pixels** is off. It is one undo step. When there is nothing to trim (an opaque background, or nothing at all), Glimmer says so and changes nothing.

## Auto Straighten

**Image › Auto Straighten** looks for a tilted horizon. When it finds one, it opens the Crop tool with the box already rotated to level it, so you can check the result before you click **Crop**. If there is no tilted horizon, Glimmer tells you. The **Level** button in the Crop tool does the same thing.

## Straighten Document

**Image › Straighten Document** looks for a rectangular object photographed at an angle, such as a sheet of paper, a receipt, a sign, a whiteboard or a screen. It corrects the perspective so the object becomes a flat rectangle and opens the result as a **new document**. Your original document stays as it was.

If Glimmer can't find such an object, it tells you.

## Image Size

Choose **Image › Image Size…** (⌥⌘I) to make the whole image larger or smaller. Type a new width or height in pixels, or click **25 %**, **50 %** or **200 %**, then click **Resize**.

![The Image Size dialog over a photo of a bakery, with Keep proportions on and the 25 %, 50 % and 200 % buttons](../screens/image-size.webp)

- With **Keep proportions** on, typing one side sets the other, so the image keeps its shape. Turn it off to set both sides yourself; the image is then stretched or squeezed.
- Each side can be 1 to 30,000 pixels.

Every layer is resampled to the new size. Masks, paths, guides and layer styles (the size of a shadow, the width of a stroke) are scaled along. Text layers stay editable, and smart objects keep their original pixels. The selection is removed. Resizing is one undo step.

Making an image larger this way adds no detail. For that, use **Upscale** in the AI panel. See [AI with OpenRouter](11-ai-with-openrouter.md#upscale).

To change the size of one layer, use Free Transform. To change the canvas without scaling the image, use Canvas Size or the Crop tool.

## Canvas Size

Choose **Image › Canvas Size…** (⌥⌘C) to give the image more room, or less, without scaling it. Use it to add a border, or to make space beside a photo for text.

![The Canvas Size dialog over a photo of a bakery, with the anchor in the center](../screens/canvas-size.webp)

1. Type the new width and height in pixels. Each side can be 1 to 30,000 pixels.
2. Under **Anchor**, click where the image should stay. With the center square, new room is shared between both sides. With the top left square, all of it is added to the right and below.
3. Click **Resize**.

New room is transparent. To fill it, add a fill layer below the image, or use **Expand** in the AI panel. If you make the canvas smaller, what is cut off is kept outside the canvas, and you can move a layer to bring it back. Paths and guides move with the image, and the selection is removed. Changing the canvas size is one undo step.

## Rotating and flipping the image

These commands in the **Image** menu turn or mirror the whole image, with every layer:

- **Rotate 90° Clockwise**
- **Rotate 90° Counterclockwise**
- **Rotate 180°**
- **Rotate by Angle…**
- **Flip Horizontal**
- **Flip Vertical**

**Rotate by Angle…** asks for an angle in degrees, clockwise when positive and counterclockwise when negative, as Photoshop's Image Rotation › Arbitrary. The image turns about its center and the canvas grows just enough to hold all of it. The new corners are transparent, or filled with the background color when the image has no transparency at all (a photo, for example). It is one undo step.

A quarter turn swaps the canvas width and height. Masks, shapes and paths turn with the image. Text layers become pixel layers. Smart objects and gradient fills keep their settings. Guides and the selection are removed. Afterwards the view fits the image to the window.

## Flipping a layer

**Layer › Flip Layer Horizontal** and **Layer › Flip Layer Vertical** mirror only the active layer, about the middle of what is on it, as Photoshop's Edit › Transform › Flip does. Its mask flips with it. Text stays editable text, smart objects keep their source, and a gradient fill's direction turns. Each flip is one undo step. The layer row's menu in the Layers panel has both commands. To rotate a single layer, use Free Transform.

## Rotating the view

**View › Rotate View Left 15°** and **View › Rotate View Right 15°**, and the two-finger rotate gesture on a trackpad, turn only your view of the canvas, for example to paint at a comfortable angle. They don't change the image. **View › Reset View Rotation** turns the view back.
