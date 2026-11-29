# macOS enhancements

Based on upstream v1.1. The macOS implementation adds:
- Multiple display overlays with independent local coordinates and cross-display snowball/snowman dragging.
- Separate falling snow and accumulated snow visibility controls. Hiding deposits does not delete them while the app is running.
- Larger snowballs with slower, snow-dependent growth and a display-sized cap.
- Gentle placement, impact-based shattering and non-destructive transient window geometry handling.
- Offline local music playback from `~/Music/WinterIsComing/` with automatic playlist refresh, track controls and volume.
- 30 FPS rendering, 15 Hz window polling, and no Accessibility permission requirement (Dock snow disabled).

No audio files are bundled. The app does not request network access. Snow objects are not persisted across app restarts.

## Build and test

On macOS with Xcode Command Line Tools:

```sh
./tests/run-macos-tests.sh
./make_app.sh
```

The tests exercise the actual scene physics and independent layers; manual GUI interaction is not covered.
