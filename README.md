<p align="center">
  <img src="./SnowWord.png" width="112" height="112" alt="SnowWord app icon">
</p>

<h1 align="center">
  <img src="./.github/assets/snowword-wordmark-light.svg#gh-light-mode-only" width="320" alt="SnowWord">
  <img src="./.github/assets/snowword-wordmark-dark.svg#gh-dark-mode-only" width="320" alt="SnowWord">
</h1>

**English** · [简体中文](README.zh-CN.md)

Has it snowed where you live yet? Do you miss the snow, or are you still waiting for the first snowfall?

Let it snow on your Mac. Type a name, a few words, or just “snow.” Press Return and watch your words take shape on the desktop. Or step into Snowfield and draw with your mouse or in the air.

[What’s new in 1.0.3](CHANGELOG.md) · Less redraw work as snow settles and melts, plus idle rendering pauses when snowfall is off.

[Download SnowWord 1.0.3](https://github.com/Chris-Tianren/snowword/releases/tag/v1.0.3) · [Release history](https://github.com/Chris-Tianren/snowword/releases) · Apple silicon, macOS 13 or later

![SnowWord 1.0.1 at first launch, with suspended snow lettering and a small pointer on the d](.github/assets/snowword-first-launch.png)

*First launch in 1.0.1. Snow starts falling, and the word takes about 5.5 seconds to appear.*

## Why SnowWord

Packed snow cracks. Loose snow takes the shape of your finger and can be brushed smooth with an open hand. SnowWord gives each kind of snow a place. **Snowscape** lets you type, break, and sweep snow on the desktop, or just watch it fall. **Snowfield** gives you a whole screen of powder to write in.

The desktop keeps a single glass input or a small snowflake within reach. Clicks pass through empty space, letter openings, and fallen snow to the apps underneath. Settings stay in the menu bar until you need them.

## Find your way around

- **Menu bar snowflake.** Switch between Snowscape and Snowfield at the top. Below, pause the desktop overlay, tuck away the word input on its own, toggle snowfall, clear the snow, open About, or quit. **Set Up Dock Snow** appears when Dock access is needed.
- **Desktop input and mini snowflake.** Press Esc to tuck away the input and keep your draft. Hover over the mini snowflake for shortcuts to the word input and Snowfield. Drag it to park it at the left, right, or bottom edge.
- **Snowfield.** Use the back arrow or Esc to return to the desktop. **Smooth Snow** clears the field. The camera control manages air drawing, and the info button at the lower right brings back the gesture guide.

## Snowscape · Turn words into snow

1. **Let the words appear.** On first launch, knock down the large `SnowWord` lettering to start. If Dock setup is needed, it appears after the lettering falls. Later launches open the input directly. Return confirms an active input-method composition first. Submit up to 50 characters, including spaces. Longer drafts stay editable. Two words stack on two lines, and longer text wraps at word boundaries when possible, up to four lines.
2. **Watch the glass become a hammer.** A cool gradient sweeps across the confirmation text while the snow lettering fades in over about two seconds. Once the words are visible, the glass contracts into a draggable hammer and the lettering is ready to touch. On hover, the glass and the snow it supports change shape together.
3. **Crack, slice, or sweep.** Click the same connected shape to make a fine crack, deepen it, and finally break the stroke near the point you hit. Some strokes sag or shed a few flakes on the second click. Drag through a letter to cut away a section, click the hammer to bring all the remaining letters down, or brush snow along the glass until it tumbles over the rounded end.
4. **Write another line.** Once the letters have fallen, an active SnowWord window opens a fresh input. If you have switched apps, it returns to the mini snowflake. Earlier snow stays on the desktop and the next line adds to it.

### Where the snow lands

Snow builds up on the tops of letters, along the glass, and at the bottom of the desktop. When SnowWord can read the bottom Dock's outline, the pile follows its top and rounded ends. Excess snow spills off the sides. The Dock pile targets roughly two thirds of the flat-floor depth, up to 32 pt. When the outline is unavailable, snow settles along the usable bottom edge.

Turn **Snowfall** off and the flakes already in the air settle before the piles melt over about a minute. Choose **Clear Snow** for a sweep. The mini snowflake hops down, pushes the snow from side to side, and returns to where it started. You can also drag the mini snowflake through a drift yourself.

![Frosted Dock setup card with an animated rounded snowbank preview and a button to open System Settings](.github/assets/snowword-dock-setup.png)

*Dock setup in 1.0.1. The frosted card shows how the snow will sit on the Dock and opens the system permissions page. As soon as the outline is available, SnowWord updates the pile in the running app. You can reopen setup from the menu bar.*

## Snowfield · Write with a mouse or in the air

Open Snowfield from the menu bar or mini snowflake. When SnowWord has focus, ⌘⇧F also works. A cool white transition opens the field and pauses the desktop scene. Your draft, letters, and piles are there when you return.

- **Mouse.** Press and drag to carve a groove. Release to lift. Trace the same line again to deepen it and watch the edges catch the light.
- **Air drawing.** Choose the camera or keep using the mouse on the first visit. Pinch your thumb and index finger to draw, and release to lift. Sweep an open palm to erase locally. A still hand hovers. **Compact reach** lets you cover the field with smaller movements if your hand tends to leave the camera frame.
- **Feedback and privacy.** A faint, aligned camera preview sits beneath the snow so your hand and the marks are visible together. The cursor changes when you start writing. The first air stroke introduces the erase gesture. Camera frames are processed on your Mac. You can stop the camera and keep drawing with the mouse, and leaving Snowfield stops capture.

![Animated guide to pinching to write and releasing to lift](Sources/WordsIntoSnow/Resources/Branding/AirDrawingGuide.gif)![Animated guide to sweeping with an open palm to erase](Sources/WordsIntoSnow/Resources/Branding/AirEraseGuide.gif)

*Pinch to write on the left, sweep to erase on the right. These are the gesture illustrations used in the app.*

## How it looks and moves

**Glass and snow have different textures.** Fine grains, soft bevels, and a thin cool edge help snow lettering stay readable on light and dark desktops. The input and compact controls use native Liquid Glass where available, with a light blur beneath. Frost grows along the parked mini snowflake and frames the Dock setup card.

**Motion follows the action.** The text takes shape before the hammer becomes available. Glass rounds over where snow falls off, and fragments settle into soft piles. The snowflake accelerates, slows, and hops as it sweeps. SpriteKit handles desktop snow and fragments. Metal renders the relief and lighting of strokes in Snowfield. The desktop scene pauses when the display sleeps and resumes on wake.

## Download, build, and support

SnowWord is free. The snow scenes and gesture recognition work offline. The GitHub 1.0.3 bundle uses an ad hoc signature and has not been notarized by Apple. macOS may block it on first launch. You can also build from source with Swift 5.10 or later:

```sh
./scripts/build-app.sh
open "dist/SnowWord.app"
```

If you enjoy having a little snow on your desktop, you can buy me a coffee from **About** in the snowflake menu. Support is optional. [Ko-fi](https://ko-fi.com/tianrenzhang) · [爱发电](https://ifdian.net/a/tianrenzhang)

[Development notes](DEVELOPMENT.md) · [Product specification](zihuaxue.md) · [MIT license](LICENSE) · [Caveat font license](Sources/WordsIntoSnow/Resources/Fonts/OFL-Caveat.txt)
