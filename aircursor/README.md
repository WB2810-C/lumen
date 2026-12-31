# AirCursor

Control your Mac's cursor with one hand and a normal webcam. Works like a trackpad in the air.
Needs macOS 14 or later. Xcode is not needed.

## Install

1. Open **AirCursor.dmg** and drag AirCursor to Applications.
2. Open it. macOS blocks it the first time, because it has no paid Apple certificate. Go to
   **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**.
3. In the AirCursor window, allow **Camera** and **Accessibility**.
4. Switch on **Hand control** and do the calibration.

**After an update** macOS sees a different app and no longer trusts the old permission. If Accessibility
looks switched on but AirCursor says it isn't, run this in Terminal and allow it again:

```bash
tccutil reset Accessibility com.wolfram.aircursor
```

## Gestures

| Gesture | What it does |
|---|---|
| Open palm, half a second | Start tracking |
| Index finger up, move your hand | Move the cursor |
| Thumb and index together, then apart | Click (twice: double click) |
| Hold that pinch (0.3 s) or move | Drag |
| Thumb and middle finger together | Right click |
| Index and middle finger up, move | Scroll |
| Fist | Pause and reposition, like lifting a mouse |

**Control+Option+H** switches everything on or off, from any app.

## Good to know

- Point **up**, not at the camera: a finger aimed at the lens looks folded.
- A click happens when the pinch **opens**. That is how a half-made fist never clicks.
- Using the real mouse or trackpad pauses hand control for one second.
- If your hand disappears for 0.12 seconds, a drag is released. After one second you need an open palm again.
- If the app crashes during a drag, a second small process releases the button.
- Camera pictures stay in memory. The app contains no code to save or send them.

## Limits

- Many webcams only do 30 pictures per second, and fewer in poor light.
- Some macOS security windows ignore simulated clicks.
- Apple's left/right guess is unreliable. The hand setting only helps when two hands are in view.

## Test it yourself

Nobody can wave a hand at a webcam in an automatic test, so these are yours. All are on the **Diagnostics** page:

- [ ] Processing, 95 out of 100: under 30 ms
- [ ] Measure stillness: 3 points or less
- [ ] The dots: at least 18 of 20
- [ ] Reset, then talk and move your hands for 5 minutes: "Clicks since reset" stays 0
- [ ] Drag a file, then take your hand away: the file drops at once

## Build it yourself

```bash
xcode-select --install
```

```bash
scripts/build-app.sh
```

`Sources/HandCore` holds the gesture logic and has tests (`swift test`, which on a Mac does need Xcode).
`Sources/AirCursor` holds the camera, mouse and windows. Only `HandTracker.swift` knows about Apple Vision.
