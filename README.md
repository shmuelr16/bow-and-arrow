# Bow and Arrow

A 3D archery game for Mac that you control with your body, through the computer's camera. No controller and no keyboard.

## How to play

- Stretch one hand forward: this hand holds the bow and aims it.
- Pull the other hand back to your cheek: the string tightens and the power goes up.
- Release (open your fingers, or pull back sharply): the arrow flies.

You can play sitting at a laptop: the camera only needs to see your hands. There is nothing to calibrate and no need to hold still: swaying is taken out of the aim, the draw keeps its power, and a hand that disappears for a moment doesn't spoil the shot.

## Detection view

A camera window in the corner shows what the computer sees: the live mirrored image, a green box around the body, a small box around each hand, skeleton lines, a dot on every joint, and a scan line. One button expands it to full screen and one hides it.

The label under the image shows:

- **State:** searching, paused, aiming, drawing or released.
- **Body %:** the average of the confidence values Vision reports for the visible joints. Vision's single whole-body value was 1.0 in every test, so it is not used.
- **FPS:** camera frames tracked per second.
- **Vision /s:** how many times a second Vision finds the joints. Optical flow follows them on the frames in between.

## Technology

A native Mac app written in Swift: SwiftUI, AVFoundation and Vision, with RealityKit coming in stage 2. All motion detection runs on the computer. The camera image is never saved or sent anywhere, and the installed app is sandboxed without network access.

- `Sources/Core`: tracking and archery rules, with no camera or interface code. Covered by `Tests`.
- `Sources/App`: camera, Vision, and the interface.
- `Scripts/install.sh`: builds the app and installs it in `/Applications`. Needs Xcode and XcodeGen.
- `Scripts/make_icon.swift`: draws the app icon.

## Known limits

- On Macs without a Neural Engine (Intel), Vision takes about 30 seconds to load each time the game opens, then finds joints about 6 times a second.
- Poor light makes hand detection much worse. The game says when the picture is too dark.
- The app is signed for local use, not notarized for sharing.

## Status

- [x] Stage 1: camera, detection view, and aim, draw and release detection
- [ ] Stage 2: detailed hands, the bow, and shooting at one target
- [ ] Stage 3: the forest, game modes, sounds and polish
