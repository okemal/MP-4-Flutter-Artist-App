# MP-4-Flutter-Artist-App

Flutter Android app for EE 471 Mini Project #4: **Andy Warhol Pop Art Studio**. It connects to:

- **Backend 1 — `MP-4-Local-Backend`** over LAN (`http://192.168.x.x:8000`): chat (`POST /api/chat`), image generation (`POST /api/images/generate`), and generated PNG fetch (`GET /generated/<file>.png`).
- **Backend 2 — `MP-4-Cloud-Backend`** over HTTP (`http://34.118.54.20:8000` by default): `POST /get/resolution` and `POST /convert/grayscale` (multipart field `image`).

## Features

- **Header:** artist title, circular-cropped Andy Warhol logo (`assets/images/andy_warhol_logo.jpg` via `ClipOval` + `BoxFit.cover`), and a runtime settings dialog for editing Backend 1 (Local) and Backend 2 (Cloud) URLs.
- **Art Studio:** artwork image box, prompt input, **Paint** button (local SDXL generation), **Resolution** button + readout, and `colorize` button. `Resolution` calls Backend 2 `/get/resolution` and displays `WxH (FORMAT · MODE)`; `colorize` calls Backend 2 `/convert/grayscale` and replaces the image box with the returned grayscale PNG.
- **Chat Studio:** chat log showing both `You` and `Andy Warhol` messages, microphone button, chat input, and **Send** button. Speech-to-text runs **on-device** via `speech_to_text` and writes the transcript into the Chat input before the user presses Send; no audio is uploaded to either backend. Each message has a copy button and selectable text; each assistant reply is automatically copied up into the Art Studio prompt box for immediate painting.

## Networking and concurrency

- Backend 1 chat requests use the latest **40 messages max** (oldest history trimmed automatically).
- Timeouts: chat **200 s** (≥ 180 s for 45 s `llama-server` boot + 120 s completion), Paint **240 s** (≥ 210 s for 5.3 s LLM teardown + 180 s `sd-cli`), generated image fetch 60 s, cloud calls 30 s.
- While a chat or Paint request is in flight (`_gpuBusy`, serialized via the local backend's `_gpu_lock` semantics), both **Send** and **Paint** are disabled; cloud actions/mic/settings are disabled too until the request completes.
- Failures are shown through `SnackBar`s with backend `{"detail": ...}` messages; the app does not crash on network or HTTP errors.

## Android configuration (`android/app/src/main/AndroidManifest.xml`)

- Permissions: `INTERNET`, `RECORD_AUDIO`
- Cleartext HTTP enabled: `android:usesCleartextTraffic="true"`
- Speech recognition service query: `<queries>` with `android.speech.RecognitionService`
- App label: `Andy Warhol Studio`

## Run locally

1. Start the local backend on your computer (LAN-reachable, bound to `0.0.0.0:8000`):
   ```bash
   cd ../MP-4-Local-Backend
   HOST=0.0.0.0 PORT=8000 ./run.sh
   ```
2. Confirm the cloud backend is running at `http://34.118.54.20:8000`.
3. Connect an Android device/emulator (USB debugging or emulator) and run:
   ```bash
   flutter pub get
   flutter run -d <device-id>
   ```
4. In the app, tap the settings gear in the header and set:
   - **Backend 1 URL:** `http://<your-computer-LAN-IP>:8000` (for example `http://192.168.1.42:8000`; on an Android emulator use `http://10.0.2.2:8000`)
   - **Backend 2 URL:** `http://34.118.54.20:8000` (or your VM's static IP/port)

## Build and test

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The debug APK is written to `build/app/outputs/flutter-apk/app-debug.apk`.

## Demo sequence

1. Open the app; show the **Andy Warhol / Pop Art Studio** header with the circular-cropped Andy Warhol logo.
2. Open runtime settings and show Backend 1 (LAN local URL) and Backend 2 (cloud VM URL).
3. In **Chat Studio**, tap the mic button, speak a prompt idea, show the on-device transcript appearing in the Chat input, then press **Send** and show the Warhol-style reply in the chat log (user and artist bubbles). Demonstrate copying a message with the copy icon (or text selection), and show that the assistant’s image prompt is automatically copied up into the **Art Studio** prompt box.
4. In **Art Studio**, press **Paint** with the auto-filled prompt, wait for the generated artwork to appear (Send stays disabled while painting).
5. Press **Resolution** and show the cloud readout (`WxH (FORMAT · MODE)`), then press **colorize** and show the grayscale PNG returned by Backend 2 in the image box.
