# OBS Auto Pro Setup

One-command OBS setup for **stream + record together**, hardware encoding, and a clean 1080p look.

## One click (Windows)

Double-click **`RUN-OneClick.cmd`**.

Or from PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Apply-OBS-Settings.ps1
```

Preview without changing anything:

```powershell
.\Apply-OBS-Settings.ps1 -DryRun
```

Common options:

```powershell
# 60 FPS instead of default 40
.\Apply-OBS-Settings.ps1 -Fps 60

# Force software encoder on any PC
.\Apply-OBS-Settings.ps1 -Encoder X264

# 720p stream, 1080p recording, 6000 kbps stream
.\Apply-OBS-Settings.ps1 -StreamWidth 1280 -StreamHeight 720 -StreamBitrate 6000
```

## What it does

- Detects GPU and picks encoder automatically:
  - Intel -> QuickSync H.264 (QSV)
  - NVIDIA -> NVENC H.264
  - Otherwise -> x264
- Switches OBS to **Advanced Output**.
- Recording: **1920x1080**, quality-based encoding (ICQ/CRF/CQP), Hybrid MP4.
- Streaming: **1280x720**, CBR bitrate (default 3000 kbps), YouTube RTMPS service with **blank stream key**.
- Enables **Record when streaming** and **Keep recording when stream stops**.
- Sets hotkeys: **F9** start recording, **F10** stop recording.
- Sets audio to AAC 192 kbps and OBS priority to `AboveNormal`.
- Backs up `global.ini`, profile config, encoder JSON, service JSON, and scene collection before writing.

> The script never stores your YouTube stream key. Paste it in OBS > Settings > Stream before going live.

## Default values

| Setting | Value |
|---|---|
| FPS | 40 |
| Recording | 1920x1080, quality 12 (QSV ICQ) |
| Stream | 1280x720, 3000 kbps |
| Format | Hybrid MP4 |
| Audio | AAC stereo 192 kbps |
| Hotkeys | F9 / F10 |

## Best professional look

- **Prefer 60 FPS** for smooth motion if the PC can hold it. `40 FPS` can feel smooth locally, but YouTube expects common rates like 30/60; 40 may be converted on upload.
- **1080p60 stream:** use 6000-9000 kbps. **1080p30:** 4500-6000 kbps. **720p30:** 3000 kbps.
- Keep **keyframe interval = 2s**.
- For local recording use quality mode (ICQ/CRF/CQP) around **16-20**. Lower number = better quality and bigger file.
- Do not use Lossless unless you archive/edit heavily.
- Use **NV12 / Rec.709 / Partial range** unless your whole pipeline is HDR.
- Avoid dropped frames first; a clean 30/60 FPS looks more professional than an unstable higher FPS.
- Good lighting, stable mic, and a uncluttered scene matter more than tiny bitrate tweaks.

If recorded files get too large, raise `-Quality` (example: `-Quality 18`).

## Publish to GitHub

Run these commands inside this folder:

```powershell
git init
git add .
git commit -m "OBS auto pro setup"
git remote add origin https://github.com/<your-user>/<your-repo>.git
git push -u origin main
```

Anyone can then download the folder and double-click `RUN-OneClick.cmd` after installing OBS once.

## Verified on this laptop

- Intel i3-1115G4 + UHD Graphics -> auto-detected QSV.
- 1920x1080 @ 40fps recording, ICQ 12, TU1, Hybrid MP4.
- Stream + Record together enabled; stream key stays blank.
- Test file: `2026-11-27 13-56-11.mp4` (8.6 s, 1920x1080@40).
