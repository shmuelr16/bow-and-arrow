# Bow and Arrow

A 3D archery game for Mac that you control with your body, through the computer's camera. No controller and no keyboard.

## How to play

Sit at your Mac and raise both hands.

- Point roughly at the target with your left hand, open or closed. The ring turns green and settles on the target. **Aim help** turns this off.
- Make a fist with your right hand to draw. The power fills by itself.
- Open your right hand to shoot. Every shot has full power, even after a quick fist.
- Or hold the space bar to draw and let go to shoot, while your hand aims.
- **Swap hands** changes which hand does what. If only one hand is in view for three seconds, it does both jobs.
- The hands don't need to stay still or stay in view. The game waits for a hand that disappears, and never shoots because of it.

## Game modes

Choose a mode in the top right corner.

- **Practice:** a target and two balloons, with no limits.
- **60 seconds:** a moving target and balloons. The clock starts with your first draw and stops while the game is paused. The five best games are saved.
- **Levels:** eight levels, each with a number of arrows and a score to reach. Later ones add moving targets, distance and wind. The game remembers how far you got.

Rings score 1 to 10 and a balloon scores 5. With several targets, the ring settles on the one you point at and follows it. Aim help also allows for the movement and the wind. In Practice and Levels, the camera now and then flies along with a bullseye in slow motion.

There is nothing to calibrate and no need to hold still. Or play with the trackpad: point, hold to draw, let go to shoot.

## The range

A 3D range at sunset: detailed hands on a bow whose limbs bend, a string that stretches, arrows that fall with gravity and stick, and sounds made in code. Your bow hand moves the bow. Your other hand draws and releases; the game places it on the string.

The target, its stand, the fences, the signpost and the lanterns were designed in Claude's 3D Builds and converted to USDZ (`Resources/Props`). Their wood grain and rope are painted in code. The forest around them is grown in code: pines and autumn trees, ferns, rocks, hills, a worn path, fireflies, falling leaves and birds, with wind and crickets in the background. **Sound** turns all sound off. Picture sharpness adjusts by itself to keep the game smooth.

## Detection view

A camera window in the corner shows what the computer sees: the live mirrored image, a green box around the body, a small box around each hand, skeleton lines, a dot on every joint, and a scan line. One button expands it to full screen and one hides it.

The label under the image shows:

- **State:** searching, paused, aiming, drawing or released.
- **Hand %:** the average of the confidence values Vision reports for the visible joints of the clearer hand. Vision's single whole-hand value was 1.0 in every test, so it is not used.
- **FPS:** camera frames tracked per second.
- **Vision /s:** how many times a second Vision finds the hand. Optical flow follows it on the frames in between.

## Technology

A native Mac app written in Swift: SwiftUI, AVFoundation and Vision, and RealityKit. All motion detection runs on the computer. The camera image is never saved or sent anywhere, and the installed app is sandboxed without network access.

- `Sources/Core`: tracking and archery rules, with no camera or interface code. Covered by `Tests`.
- `Sources/App`: camera, Vision, and the interface.
- `Scripts/install.sh`: builds the app and installs it in `/Applications`. Needs Xcode and XcodeGen.
- `Scripts/make_icon.swift`: draws the app icon.

## Known limits

- On Macs without a Neural Engine (Intel), Vision takes about 12 seconds to load each time the game opens, then finds hands about 4 to 5 times a second while the 3D view runs.
- Poor light makes hand detection much worse. The game says when the picture is too dark.
- The app is signed for local use, not notarized for sharing.

## Status

- [x] Stage 1: camera, detection view, and aim, draw and release detection
- [x] Stage 2: detailed hands, the bow, and shooting at one target
- [ ] Stage 3: game modes, moving targets, wind, the follow camera and the crafted props and the forest are done; 3D fingers that follow the player's own fingers are next
