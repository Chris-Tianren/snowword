# Project Name: SnowWord
**Target Platform:** macOS Native App (Desktop Overlay)  
**Tech Stack:** Swift, SpriteKit (2D rendering and physics), AppKit (windows, frosted glass, and input), Core Text (glyph layout)

## 1. Product Goal & Design Principles

SnowWord turns a line of text into a suspended sculpture of compacted snow. The user can crack it, loosen part of its structure, and finally shatter the whole line. The pieces fall and build up along the bottom of the desktop.

- **Thing-ism (物件感).** The intact lettering has a continuous surface, a fine snow texture, and a sense of weight. Cracks and falling pieces make the material feel brittle.
- **Dieter Rams / Apple Minimalism.** Use a borderless overlay and a single frosted-glass input. Keep the desktop free of persistent controls, click counters, and instructions during the sculpture interaction.
- **Typography first.** Use PingFang SC for Chinese UI and text, and Caveat (weight 650) for Latin snow lettering, numerals, dates, and supported punctuation. Aim for casual adult handwriting on a fogged window. Preserve the natural gaps, stroke shapes, and open counters as the snow gains thickness.
- **Interaction rhythm.** Light snow begins with the first-launch introduction or with the input on later launches. The text takes shape and hangs still. The first click cracks the touched connected shape, the second weakens it, and the third releases that shape. Snow from earlier lines stays visible and settles into the piles as the next line begins.

## 2. Interaction Loop

**First launch.** Snow starts falling as `SnowWord` fades in at the center of the desktop over 5.5 seconds. A rounded, outlined pointer with a cool glow pulses with its tip on the upper stroke of the `d`. Once the entire sculpture falls, open the input and remember that the introduction is complete. Dev Mode can replay it with First Launch Preview.

1. **Open and type.** On later launches, the frosted-glass field fades in and receives keyboard focus. Center it horizontally, with the center of the glass about one fifth of the usable screen height up from the bottom. Ease in sparse snowfall from the top of the overlay as soon as the glass appears. Use the muted placeholder “Type and press 'return' to create SnowWords.”. While typing, the trailing clear button erases the draft and keeps the editor focused. Its circular background appears only on hover.
2. **Confirm.** Return submits a nonblank entry. Exactly two words are stacked. Longer entries wrap at word boundaries when needed, with a maximum of four rows. Count up to 50 user-perceived characters in the draft, including spaces, and trim surrounding whitespace before layout. Above the limit, keep the draft editable, tint the entered text and the “Maximum 50 characters.” message below it the same cool rose red, and block submission. Deleting back to the limit restores the usual text color. Fit the sculpture to the available screen area and show English feedback if it cannot fit. When an input method is still composing text, Return first confirms that composition and leaves the field open. For valid input, fade away the caret and editable text and sweep a frost-colored gradient from left to right across “Here comes snow magic!”. Keep the pane at full width for the entire two-second sculpture fade-in. When the sculpture reaches full opacity, contract the pane horizontally toward the trailing control until only the draggable hammer remains. The hammer keeps the input pane's Liquid Glass and blur, with a subtle circular highlight on hover. Clicking the hammer releases all remaining snow lettering. While typing, hover to stretch the pane and its snow coat toward the edge. Let a small glass drop form there, thin its neck, and grow after separation as the pane settles. Hovering over the detached drop gives one bounce and shows a tooltip. The drop, Escape, and app switching park the snowflake at the lower right. A drag can snap only to the left, right, or bottom edge. Enable hits after the sculpture fade completes.
3. **Crack.** The first click adds a fine crack starting at the contact point. The sculpture holds its shape and stays suspended.
4. **Loosen.** The second click widens and extends the first crack. A distant second hit can also open a smaller crack at the new contact point. Where the affected glyph geometry supports it, a section sags or tilts slightly. Each visibly loosened section sheds a few small snow chunks while its main mass remains suspended. A click that only enlarges the crack does not require any chunks to fall.
5. **Collapse.** The third click fractures the struck letter near the contact point within its connected shape. Other letters attached to the same silhouette may drop whole. Disconnected letters retain independent click counts unless a large falling body knocks them loose. Whole letters crack, compress slightly, and settle into the pile on impact. Earlier chips stay in the existing pile.
6. **Continue.** Once the words have cleared the central sculpture area, expand the hammer into a blank editable field if SnowWord is still active. If another app is active, restore the compact snowflake and let the user click to expand it. Every new line starts with a fresh click count and adds to the existing piles.
7. **Dismiss and reopen.** Escape parks the input as a snowflake button and preserves any unsubmitted draft. The status menu starts with “Hide SnowWord Overlay” or “Show SnowWord Overlay”. That control pauses and resumes the whole overlay while preserving its state. “Hide word input” fades the input or its compact control and lets settled shelf snow fall. “Show word input” restores the input or the hammer for an active sculpture. Turning snowfall off stops new flakes immediately, lets airborne snow settle, and melts the banks over one minute. “Quit SnowWord” exits the app.
8. **Clear snow.** A visible compact glass button jumps in an arc to the bottom center, lands with a small bounce, and sweeps left first. When the bottom Dock is detected, the sweep starts over its center and ends at its edges. A short inward hop signals each reversal. On the longer rightward pass it starts briskly, eases off midway, and pushes faster again before braking at the edge. Check the remaining snow after the first pair of passes and make only as many follow-up passes as needed within the sweep budget. Return the button to its original spot. If there is no compact button, a temporary snowflake fades in as it falls from about a fifth of the screen height and fades out when finished.

Each full primary-button click on a visible part of the suspended lettering advances the count for that connected part of the sculpture. Letter holes, gaps, empty desktop space, and falling or settled snow do not advance it. A rapid series of distinct clicks follows the same order, and the third click can interrupt an ongoing sag animation.

**Cut or sweep by dragging.** A drag starting on visible lettering cuts locally along the pointer path. A cut that separates a region from its parent stroke releases it under gravity. A partial cut leaves a seam. The drag can cross spaces and affect multiple letters, and it never advances the click count. A drag starting on settled snow above the glass instead sweeps the pile sideways. Snow gathers briefly ahead of the pointer and tumbles to the bottom when pushed past an edge. The first hit decides the gesture, and the overlay tracks it through release.

A compact snowflake button can be dragged freely and springs to the nearest left, right, or bottom edge on release. Clicking it opens the pane at the default position, where it can be dragged again. While hovering, the glass and the snow-supporting surface share the same animated outline. Dragging the compact button through the bottom snow pushes the drift ahead of it. At the approached screen edge the displaced snow slides off-screen. Only a thin rim of bottom snow draws in front of the compact button. Dragging the full pane leaves the bottom drift alone.

## 3. Overlay & Input

- The status menu places About immediately above Quit SnowWord. About uses a native macOS panel with a close button, space for the logo, the product name and version, an optional support link, and a single credits line. The support button opens the configured HTTPS page in the default browser.
- AppKit manages a transparent, borderless floating window. It captures pointer events on the editable input, suspended lettering, and settled snow just above the shelf. Empty regions around the glass, glyph holes, airborne snow, and the bottom pile pass events through to the app underneath.
- AppKit presents the lower input as a frosted capsule. Round both ends to half the panel height and layer a subtle background blur under the native Liquid Glass where supported. Use the same combination on the compact button. Only the editable input needs keyboard focus. Keep the pane's visible top edge and collision boundary aligned through the full sculpture cycle.
- SpriteKit renders the sculpture and runs detached pieces on a clear scene. Convert pointer locations into scene coordinates and use the current glyph silhouette for hit testing, including after any section shifts.

## 4. Snow Geometry & Physics

### Intact sculpture

Shape the submitted line and retain the positioned glyph outlines, including counters and separate marks. Use the shapes to render a continuous grainy snow relief. Give the relief a broader shaded bevel, soft low-frequency shading, sparse ice facets, and a restrained cool outline for light desktops. Tighten spacing within Latin words and build tapered connectors where adjacent Caveat strokes naturally approach. Tune exit and entry heights and tangents by letter. Preserve pen lifts for combinations such as ll, lt, and wf. Include bridges in the physical silhouette. Preserve word spaces, counters, and independent symbols. Each visibly connected part has its own damage state. Retain ownership by letter inside each connected mask so the clicked letter can fracture independently of the attached parts. Keep its main geometry suspended through the first two clicks. Use the outlines or their masks to clip crack rendering and to derive visible sections and breakable fragments.

### Structure-aware deformation

On the second click, derive any movement from the stroke and junction near the crack. Keep the section attached where it bends or pivots, and use a small displacement so the glyph remains readable.

- **T / F.** A cracked free end of a crossbar can dip around its joint with the stem.
- **A / H.** A hit near a crossbar joint can loosen that bar or one side of it while the main stems hold.
- **O / C.** A hit in a curved stroke can shift a short arc along the crack. Preserve the central opening of an O.
- **i / j and non-Latin text.** Treat dots and other detached marks as part of the glyph, and use the actual outline for local motion. For Chinese and other scripts, use the visible stroke geometry and junctions. If the local structure has no convincing section to loosen, the second click only grows the crack.

### Breakup and accumulation

- Create dynamic physics bodies for visible chips, cut parts, and intact pieces or impact-driven fragments. Keep the larger remainder after the local fracture and give loosened pieces a gentle tumble. Use the visible glyph shapes as the source of the fragments so the collapsed mass comes from the lettering. Give the pieces a small outward impulse and let gravity drive the fall.
- Use SpriteKit gravity `dy: -9.8`, zero restitution, friction `0.94`, linear damping `0.42`, and angular damping `0.51`. Fragments contact the underlying terrain or are absorbed on crossing the visible snow surface. Overlapping fragment hulls do not collide with one another in flight.
- Follow the capsule curve at the ends of the glass shelf. Rest snow on the detected bottom Dock’s flat top and rounded upper corners. Snow beyond either Dock edge falls off-screen. Excess snow and snow pushed by the clear-snow action leave through those same edges. When the exact span is unavailable, use the lower usable edge. A narrow auto-hide activation strip is not a snow ledge. Fragments that land on the shelf can settle there. Fragments that miss it or tumble off an end fall to the bottom.
- Represent settled snow on each surface with a coarse height profile drawn as an image in a narrow rectangular band. Absorb later fragments as they cross the visible surface. Keep the underlying terrain collision geometry stable while the bank widens and compacts. Sweeping transfers snow along a broad shallow band and limits how high it can gather ahead of the pointer. Distribute plowed snow into a shallow bank with a tapered wake. Let small amounts shed as a dusting and larger amounts fall as compact rounded or short oval clumps. Size the falling chunks from the shed amount and cap their width at 24 points.

### Snowfall & performance budgets

- Start at about three ambient flakes per second after a gentle ramp, with at most 40 in flight. Use open, translucent crystals about 6–14 pt across with cool shading, a slow fall, and gentle side-to-side drift. Each flake checks its previous and current positions against the shelf and bottom profiles. On contact with a support surface or a snow letter it compresses slightly and sinks into the bed in one direction. The settling profiles move toward their target heights between frames. Cast a thin coat on the up-facing stroke of a snow letter.
- Start with a cap of 60 active rigid bodies across clicks, cuts, and sweeps. Keep the most visible chunks when that budget is tight. Route fine debris through pooled sprites and merge settled mass into the piles. Keep the silhouette and snow texture cached until a crack, cut, or breakup changes them. Refresh the pile drawing when its profile changes.
- Aim for 30 fps during ambient snowfall and up to 60 fps during active cuts, sweeps, and collapse. Reduce new flakes and fine debris first if frame times are consistently high. Pause rendering and spawning while the display is asleep or the session is locked. Resume at the normal rate on wake, with no burst of missed snowfall.
- Start thinning the shelf pile around 12–16 pt and the bottom pile around 6% of usable screen height, capped at 48 pt. Keep new deposits low and wide, and taper older visible snow gradually over tens of seconds. Blend the remaining edge and settle by checking the changing height profile over the fixed terrain. Route excess shelf snow over the ends. Keep a thin residual layer during ongoing snowfall so the piles never visibly reset.

## 5. Implementation & Verification Order

Verify each step before proceeding to the next.

1. Build the AppKit overlay and verify that empty areas pass pointer input through to other apps.
2. Build the frosted-glass field and menu-bar actions. Verify lower-center positioning, Return, input-method composition, input limits, blank submissions, Escape, and draft restoration.
3. Embed the clear SpriteKit scene. Fade in the intact text midway between the glass and screen top. Verify that its edges, counters, and spaces match the visible click targets.
4. Implement the first and second clicks. Verify near and distant second clicks, structure-specific sagging and chips, and the crack-only outcome.
5. Implement drag cuts, the third-click breakup, and collisions on the glass and bottom surfaces. Verify that local cuts release only separated sections and that the third click fractures the struck letter while unconnected letters stay suspended. Verify intact neighbors only crack on contact and the mound grows without stepping.
6. Connect the field's automatic return and implement shelf sweeping. Verify that clumps cross the edge and fall, the bottom remains click-through, and switching apps during collapse preserves keyboard focus.
7. Add sparse ambient snowfall, pile thinning, and performance limits. Verify slow accumulation on both surfaces, gradual thinning, and stable resource use through repeated maximum-length submissions and prolonged snowfall.

## 6. Developer Mode

Enable with the `--dev` launch argument. Open a small test panel automatically near the upper-right edge of the usable screen. The panel and snowflake menu can reset the current scene, load a two-row example, seed shelf snow, pause and resume ambient flakes, and simulate a narrow Dock. Reopen the panel from the snowflake menu or with Command–Shift–D while the app has focus. Keep these controls exclusive to Dev Mode.
