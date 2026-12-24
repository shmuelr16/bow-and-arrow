# Bow and Arrow: instructions for Claude Code

A 3D archery game for Mac, controlled by body movement through the camera.

## Fixed rules

- A native Mac app in Swift. No Electron and no wrapped browser.
- The deliverable is a finished app (`.app`), installed in `/Applications` and opened with a double-click. Never require a run command.
- All motion detection runs on the computer. Never save or send images or video from the camera.
- The in-game interface is in English.
- Talk to the user in English.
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
- Target: macOS 15 and later

## Detection principles

- The confidence shown on screen is the real confidence value that Vision returns, never an invented number.
- Camera processing runs separately from rendering, so the game stays smooth.
- When the body leaves the frame the game pauses, and never fires by mistake.
