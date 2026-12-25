# Bow and Arrow: instructions for Claude Code

A 3D archery game for Mac, controlled by the hands through the camera, by an Android phone, or with the trackpad.

## Fixed rules

- A native Mac app in Swift. No Electron and no wrapped browser.
- The deliverable is a finished app (`.app`), installed in `/Applications` and opened with a double-click. Never require a run command.
- All motion detection runs on the computer. Never save or send images or video from the camera.
- The in-game interface is in English.
- Original design only: no characters, names or designs from existing games or films.

## 3D models

- Never use Blender.
- Solid props (targets, stands, fences, signs, lanterns) are made with Claude's 3D Builds, then converted to USDZ.
- The bow, the string and the arrows are in-game visuals built in RealityKit code, not in 3D Builds.
- The hands are super detailed: one smooth skinned mesh with a full finger skeleton, built in code.

## Commits

- Never put personal details in commit messages, code or files.
- Before the first commit, make sure `git config user.email` in this repo is the GitHub noreply address.

## Technologies

- SwiftUI for the interface, RealityKit for 3D
- AVFoundation for the camera
- Vision for detecting body and hand joints
- Network for the phone: a small local web server with a WebSocket
- Target: macOS 15 and later

## Detection principles

- The confidence shown on screen is the real confidence value that Vision returns, never an invented number.
- Camera processing runs separately from rendering, so the game stays smooth.
- When the body leaves the frame the game pauses, and never fires by mistake.

## Controls

- One `InputMode` at a time: camera, phone or trackpad. Every mode gives the same `ArcheryOutput`, so game modes, scoring and arrows never depend on the control.
- The camera runs only in camera mode, and the phone's server only in phone mode.
- A shot counts only when an arrow really leaves the bow.

## Phone

- The page is `Resources/phone.html`. The connection is in `PhoneServer`, `WebTalk` and `Certificate`, and the aim in `PhoneAim`.
- One phone, only with the code, only from the local network. The sandbox gets `network.server` and nothing more.
- A lost connection pauses the game and never shoots.
- The delay on screen is measured, never invented.
- Never commit the certificate, its key, a real local address or a code. Pictures show the example address `192.0.2.10`.
- Next step: draw and release on the phone, vibration, a version without sensors over plain HTTP, and automatic reconnecting.

## Checks

- `CoreTests` covers everything in `Sources/Core`. Run it before every commit.
- Raise the version in `project.yml` for a release, then run `Scripts/package.sh`.
