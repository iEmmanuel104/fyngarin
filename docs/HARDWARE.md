# Fyngarin — Hardware Roadmap (the "advanced build")

Software alone (Tier A) works today. Each tier below removes a limitation of the one before it.
Prices are rough guides; check current listings.

| Tier | What | Fixes | Rough cost |
|---|---|---|---|
| A | Built-in camera + software lighting stack; iPhone on a lid/MagSafe mount | — | $0–20 |
| B | Sistine-style mirror clip | Real **on-glass** touch instead of air pinch | ~$5 |
| C | Off-the-shelf depth sensor (OAK-D Lite or Orbbec Femto Bolt) | Works in **total darkness**; true 3D → "virtual touch plane" | ~$150–420 |
| D | **Fyngarin Bar** (custom) | Lighting-independent, high-fps, low-latency, optional laser touch plane | ~$70–120 in parts |

---

## Tier A — no new hardware
- Built-in 1080p camera: fine in normal light; the lighting stack (enhancement, edge light, adaptive profiles)
  stretches it into dim rooms.
- **iPhone 15 Plus via Continuity Camera**: larger sensor, much less noise in the dark. Mount it on the lid with
  Apple's / Belkin's MagSafe Continuity mount; pick it in *Camera* in the menu. (Desk View's ultra-wide is a future
  option for tabletop/keyboard-area gestures.)

## Tier B — mirror clip for on-glass touch (Project Sistine approach)
File: [`hardware/sistine-mirror-clip.scad`](../hardware/sistine-mirror-clip.scad) (parametric OpenSCAD).

- Clips over the top edge of the lid, holding a small **front-surface mirror** in front of the camera at ~40–50°,
  so the camera looks down across the glossy XDR glass.
- A **convex** mirror (e.g. 30–40 mm car blind-spot mirror) covers the full 14" screen; a flat one covers the
  upper-middle area only (Sistine's limitation).
- Measure your lid thickness and camera position and set `lid_thickness`, `mirror_angle`, `mirror_d`.
- Software side: `TouchModeDetector` (finger meets its reflection = touch), see ARCHITECTURE.md §Phase 5.
- Note: a nano-texture display would kill the reflection cue; the standard glossy XDR panel is ideal.

## Tier C — off-the-shelf reference sensors
- **Luxonis OAK-D Lite**: stereo depth + RGB, runs MediaPipe hand models on the device
  (geaxgx/depthai_hand_tracker). Backend: a small DepthAI process streaming landmarks over a local socket into a
  `HandTracker`.
- **Orbbec Femto Bolt** (~$418): time-of-flight depth for reliable touch on a desk or wall.
- **Not recommended: Leap Motion Controller 2.** Its maker, Ultraleap, entered administration on 19 Oct 2026 (per the
  JARVIS feasibility report), so don't build on its SDK. Keep every sensor behind the `HandTracker` protocol so no
  single supplier sits in the core.

## Tier D — the Fyngarin Bar (custom, clip-on, USB-C)

```
   ┌────────────────────────── 3D-printed bar clipped on top of the lid ───────────────────────────┐
   │  [IR LED ×3]   [ OV9281 mono global-shutter cam + 850nm IR-pass filter ]   [IR LED ×3]        │
   │                [ VL53L5CX 8×8 ToF ]        [ RP2040 ]   [ USB 2.0 hub IC ]                    │
   └───────────────────────────────────────────────┬───────────────────────────────────────────────┘
                                                    │ USB-C (one cable)
                  UVC camera (/dev video) ◄─────────┤
                  USB-CDC serial (LED + ToF) ◄──────┘
   Optional: 850 nm Class-1 line laser module(s) at the bottom bezel → light plane 1–2 mm above the glass
```

### Bill of materials
| Part | Purpose | Notes |
|---|---|---|
| OV9281 1 MP mono **global-shutter** UVC camera, **no IR-cut filter** (Arducam/Waveshare) | Sees 850 nm; 100–120 fps; no rolling-shutter smear | Verify the exact fps/resolution mode before buying (listings disagree) |
| 850 nm **IR-pass** filter (M12 or stick-on) | Blocks visible light → image lit only by our LEDs | "IR-pass", not "IR-cut" |
| 6× high-power 850 nm IR LEDs (e.g. OSRAM SFH 4715-class) + constant-current driver | Illuminate hands | Keep within IEC 62471 exempt group; diffuse; never stare into them |
| RP2040 board (e.g. Pico / Seeed XIAO RP2040) | LED strobing, ToF readout, USB-CDC | Arduino or Pico SDK |
| VL53L5CX 8×8 multizone ToF (optional) | Hover distance → touch plane | I²C to RP2040 |
| USB 2.0 hub IC / tiny hub board | One USB-C cable for camera + MCU | |
| 850 nm **Class 1** line-laser module(s) (optional) | Laser light plane for on-glass touch | Class 1 only. Eye safety first |
| Enclosure (3D-printed, PETG) | Clip + LED bezels | Matte black inside to stop reflections |

### Ambient-light cancellation (the key trick)
The RP2040 blinks the LEDs at **half the camera frame rate**. Fyngarin classifies each frame as lit or unlit by its
mean brightness (discarding rare mixed frames), and tracks on **lit − unlit**. Sunlight, lamps and screen glow appear
in both frames and cancel out; only what our LEDs light up (your hand, ~20–60 cm away) remains. Strict hardware sync
isn't needed with a global shutter and short exposure. If the camera board exposes a strobe/trigger pin, sync to it
for zero mixed frames.

### Software plan for the bar
1. `IRCameraSource`: UVC capture (already works — it's just another `.external` camera).
2. `FlashDifferencer`: lit/unlit classification + subtraction (Accelerate/vImage).
3. Tracker: try Vision on the differenced mono image first. **Unknown: Vision is trained on RGB.** Fallbacks:
   (a) `IRBlobTracker` — contour/fingertip detection on the clean differenced image (classical, very robust with
   active IR), (b) Core ML MediaPipe backend, (c) fine-tune a small landmark model on recorded IR sessions.
4. Optional ToF → touch plane; optional laser plane → `TouchModeDetector` sees bright blobs where fingers break the sheet.

### Safety
- IR is invisible: you can't see how bright it is. Use datasheet radiant intensity, diffusers, and the exempt group.
- Lasers: **Class 1 modules only**, mounted so the plane runs parallel to and just above the glass, never toward eyes.
