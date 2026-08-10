# Smart Pothole Detection — Mobile App (Flutter)

On-device YOLOv8 pothole detection: camera → TFLite inference → GPS tag →
POST to the backend's `/api/v1/detections`.

## Setup

These files are a drop-in `lib/`, `pubspec.yaml`, and `assets/` — you still
need a real Flutter project shell around them since `flutter create` sets
up platform-specific files (Android/iOS Gradle configs, Info.plist, etc.)
that aren't practical to hand-write.

```bash
flutter create --org com.yourname pothole_mobile
cd pothole_mobile
# Now copy this project's lib/, pubspec.yaml, and assets/ into the new
# project, overwriting the generated defaults.
flutter pub get
```

Then:
1. Add the permissions from `android/MANIFEST_PERMISSIONS.txt` to
   `android/app/src/main/AndroidManifest.xml`.
2. Get your trained model in place: see `assets/model/PLACE_MODEL_HERE.txt`
   (run `export_tflite.py` from `pothole-ml`, copy the `.tflite` file here).
3. Set `apiBaseUrl` in `lib/main.dart` to point at your running backend.
   - Testing on an Android emulator with the backend on your dev machine:
     use `http://10.0.2.2:8000` (already set as the default).
   - Testing on a real phone: use your machine's LAN IP, e.g.
     `http://192.168.1.5:8000`, and make sure the phone is on the same
     Wi-Fi network as the backend.
4. `flutter run`

## What each file does

| File | Purpose |
|---|---|
| `lib/main.dart` | App entrypoint, sets backend URL |
| `lib/screens/camera_screen.dart` | UI: camera preview, start/stop, wires capture → inference → GPS → API |
| `lib/services/detection_service.dart` | Loads TFLite model, preprocesses frames (letterbox), decodes YOLOv8 output, runs NMS |
| `lib/services/location_service.dart` | GPS permission handling + position stream |
| `lib/services/api_service.dart` | POSTs each detection to the backend |
| `lib/models/pothole_detection.dart` | Simple data class for one decoded detection |

## The trickiest part: output tensor shape

`detection_service.dart` assumes the exported model's output tensor is
shaped `[1, 5, N]` — `(cx, cy, w, h, confidence)` across `N` anchor points,
for a single class (pothole). This is what Ultralytics typically produces,
but versions vary, and yours might come out as `[1, N, 5]` instead.

**Before trusting any detections from this app**, verify the shape (the
export script prints instructions for this) and, if it differs, swap the
indexing in `DetectionService._decodeOutput` — loop over axis 1 instead of
axis 2. Getting this wrong doesn't crash the app, it just silently
produces garbage boxes, so don't skip this check.

## Performance notes

- Inference is throttled to roughly 2 frames/second (`_inferenceInterval`
  in `camera_screen.dart`) — a phone CPU/GPU can't keep up with 30fps
  YOLOv8 inference, and it doesn't need to since a pothole stays in frame
  across many frames as the vehicle approaches it.
- `ResolutionPreset.medium` keeps camera frames small, which matters more
  for the YUV→RGB conversion cost than the model inference itself.
- If inference is still too slow on your test device, re-export with
  `--int8` quantization (see `export_tflite.py`) — smaller and faster, at
  a small accuracy cost.

## Known gaps / next steps

- **No local detection review UI.** Right now the app just fires
  detections at the backend silently. A live overlay drawing bounding
  boxes on the camera preview (using the `x1,y1,x2,y2` already computed
  in `PotholeDetection`) would make demoing this much more convincing —
  happy to build that next if useful.
- **No offline queueing.** If the phone loses connectivity mid-drive,
  `ApiService.postDetection` just logs a failure and moves on — the
  detection is lost. A local SQLite queue that retries on reconnect would
  fix this for real-world use (not needed for a controlled demo).
- **GPS accuracy in a moving vehicle.** `LocationAccuracy.high` with a 1m
  distance filter should update frequently enough while driving, but
  test this against your actual `MATCH_RADIUS_METERS` setting on the
  backend — you may need to tune one or the other after a real test drive.
