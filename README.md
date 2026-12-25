# Bow and Arrow

[![Tests](../../actions/workflows/tests.yml/badge.svg)](../../actions/workflows/tests.yml)
[![Download the latest release](https://img.shields.io/badge/download-latest%20release-2ea44f)](../../releases/latest)
![macOS 15 or later](https://img.shields.io/badge/macOS-15%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-RealityKit-F05138?logo=swift&logoColor=white)
![Camera images stay on your Mac](https://img.shields.io/badge/camera-stays%20on%20your%20Mac-2ea44f)

A 3D archery game for Mac that you play with your bare hands, through the computer's camera, or with your phone as the bow. No controller and no keyboard.

![Drawing the bow at the target](docs/draw.jpg)

## New: play with your phone

Your Android phone can now be the bow. Point it at the screen, and the bow, the string and the hands in the game follow it. There is nothing to install on the phone: scan a QR code and play.

![Aiming at a balloon with the phone. The small phone in the corner moves like the real one](docs/phone.jpg)

| Scan the code | On the phone |
| --- | --- |
| ![The screen with the QR code and three short steps. The address and code are examples](docs/connect.jpg) | ![The string on the phone, almost fully drawn. On the right, the version for two thumbs with a field for the aim](docs/phone-page.jpg) |

Slide your thumb down the string on the phone to draw, and lift it to shoot. [How to play with your phone](#with-your-phone)

## More pictures

| Your fingers, copied | 60 seconds |
| --- | --- |
| ![The hand in the game holds up two fingers](docs/hands.jpg) | ![A moving target and balloons](docs/sixty-seconds.jpg) |
| **Levels** | **Start** |
| ![Level 8, far away and with wind](docs/levels.jpg) | ![The start screen](docs/start.jpg) |

## Install

1. Download `BowAndArrow-Mac.zip` from the [latest release](../../releases/latest) and open it.
2. Move **Bow and Arrow** to the Applications folder and open it.
3. The first time, macOS says it can't check the app, because it isn't notarized by Apple. Open **System Settings**, then **Privacy & Security**, scroll down and choose **Open Anyway**.
4. To play with your hands, allow the camera when macOS asks. Without a camera, play with your phone, the trackpad or a mouse.

## How to play

Choose **Camera**, **Phone** or **Trackpad** on the start screen, or later in **Settings**. The game remembers the choice. Only the chosen one runs: the camera is off in the other two.

### With your hands

Sit at your Mac and raise both hands. The first time, a short guide on the screen leads you through one shot. To see it again, choose **Settings**, then **Show me how to play**.

- Your left hand aims, open or closed. The ring is always on a target. With several targets, move your hand toward the one you want. **Aim help** turns this off, for a real challenge.
- Make a fist with your right hand to draw. The power fills by itself.
- Open your right hand to shoot. Every shot has full power, even after a quick fist.
- Or hold the space bar to draw and let go to shoot, while your hand aims.
- **Swap hands** changes which hand does what. If only one hand is in view for three seconds, it does both jobs.
- The hands don't need to stay still or stay in view. The game waits for a hand that disappears, and never shoots because of it.

**Settings** holds the sound, aim help, hand swap and control choices. The game remembers them.

### With your phone

An Android phone with Chrome becomes the bow. Nothing is installed on it. The phone and the Mac must be on the same Wi-Fi.

1. Choose **Phone**, then **Play**. If the Mac asks about incoming connections, click **Allow**.
2. Scan the QR code. Chrome warns that the connection is not private, because the page comes from this Mac. Tap **Advanced**, then **Proceed**.
3. Hold the phone upright, point its back at the middle of the screen and tap **Start**. That is the middle, and **Center** resets it.

Pointing the phone left, right, up and down aims. Rolling it only leans the bow. Put your thumb on the string and slide down: the farther, the stronger. Lift it to shoot. Slide back up before lifting to cancel. The phone shakes lightly while you draw, and in its own way for a shot, a hit and a bullseye. With **Aim help**, the ring is drawn onto a target once it is close, and moves freely everywhere else.

The small phone in the bottom left corner moves like yours and shows the power and the measured delay. If the connection drops, the game pauses and never shoots because of it. The phone comes back by itself. After a call or a locked screen, tap **Center** if the aim is off.

**Without motion sensors:** choose **No motion sensors? Use two thumbs** under the QR code steps. One thumb drags the aim and the other draws and shoots. This page needs no certificate, so it is not encrypted. Use it only on your own Wi-Fi.

## Game modes

Choose a mode in the top right corner.

- **Practice:** a target and two balloons, with no limits.
- **60 seconds:** a moving target and balloons. The clock starts with your first draw and stops while the game is paused. The five best games are saved.
- **Levels:** eight levels, each with a number of arrows and a score to reach. Later ones add moving targets, distance and wind. The game remembers how far you got.

Rings score 1 to 10 and a balloon scores 5. With several targets, the ring settles on the one you point at and follows it. Aim help also allows for the movement and the wind. In Practice and Levels, the camera now and then flies along with a bullseye in slow motion.

There is nothing to calibrate and no need to hold still. Or play with the trackpad: point, hold to draw, let go to shoot.

## The range

A 3D range at sunset: detailed hands on a bow whose limbs bend, a string that stretches, arrows that fall with gravity and stick, and sounds made in code. The hands in the game copy yours: where they are, how they turn, and the bend of every finger. The left one holds the bow, which moves and leans with your hand. The right one is free until you make a fist; then it takes the string. A still hand stays still in the game. Moving toward or away from the camera is not copied.

The target, its stand, the fences, the signpost and the lanterns were designed in Claude's 3D Builds and converted to USDZ (`Resources/Props`). Their wood grain and rope are painted in code. The forest around them is grown in code: pines and autumn trees, ferns, rocks, hills, a worn path, fireflies, falling leaves and birds, with wind and crickets in the background. **Sound** turns all sound off. Picture sharpness adjusts by itself to keep the game smooth.

## Detection view

A camera window in the bottom left corner shows what the computer sees: the live mirrored image, a green box around the body, a small box around each hand, skeleton lines, a dot on every joint, and a scan line. One button expands it to full screen and one hides it.

The label under the image shows:

- **State:** searching, paused, aiming, drawing or released.
- **Hand %:** the average of the confidence values Vision reports for the visible joints of the clearer hand. Vision's single whole-hand value was 1.0 in every test, so it is not used.
- **FPS:** camera frames tracked per second.
- **Vision /s:** how many times a second Vision finds the hand. Optical flow follows it on the frames in between.

## Technology

A native Mac app written in Swift: SwiftUI, AVFoundation and Vision, and RealityKit. All motion detection runs on the computer. The camera image is never saved or sent anywhere, and the installed app is sandboxed.

In Phone mode, and only then, the Mac serves one page to one phone, only with the 4 digit code and only inside the local network. The app may accept connections and has no right to open any. The certificate for the page is made on each Mac and kept in its Keychain.

- `Sources/Core`: tracking and archery rules, with no camera or interface code. Covered by `Tests`.
- `Sources/App`: camera, Vision, and the interface.
- `Scripts/install.sh`: builds the app and installs it in `/Applications`. Needs Xcode and XcodeGen.
- `Scripts/package.sh`: builds the zip for a release.
- `Scripts/make_icon.swift`: draws the app icon.

## Known limits

- On Macs without a Neural Engine (Intel), Vision takes about 12 seconds to load each time the game opens, then finds hands about 4 to 5 times a second while the 3D view runs.
- Poor light makes hand detection much worse. The game says when the picture is too dark.
- Playing with the phone was made for Chrome on Android. Other phones and browsers are untested.
- The app is not notarized by Apple, so macOS asks for an extra step the first time.

## Status

- [x] Stage 1: camera, detection view, and aim, draw and release detection
- [x] Stage 2: detailed hands, the bow, and shooting at one target
- [x] Stage 3: game modes, moving targets, wind, the follow camera, the crafted props, the forest, hands that copy the player's own, and a guide for the first shot
- [x] Phone, step 1: connection and aiming
- [x] Phone, step 2: drawing and shooting on the phone, vibration, and reconnecting
