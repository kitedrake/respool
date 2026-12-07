# Respool

A macOS app (SwiftUI, Liquid Glass) for converting videos. Drop files or whole folders on the window (or the Dock
icon), pick a preset, press **Convert**. The presets cover the everyday jobs: a 4K film turned into a normal 1080p
file that doesn't fill a tablet, a phone clip small enough for a messenger, a video that streams like YouTube's.
Everything underneath is adjustable: codec, encoder, quality or target size, resolution, frame rate, HDR, cropping,
audio tracks and channels, subtitles, trimming, file names.

- **Bottom bar**: the preset, the largest picture size, a quality menu (constant quality, or **Fit a File Size**:
  every video comes out under that many megabytes) and where files go (**Next to Originals** or a folder, with
  recent folders, "keep folder structure" and what to do when a file already exists). **Convert** converts every
  video in the list; **Stop** ends a batch (⌘.).
- **Settings** (toolbar button or ⌥⌘I) holds the rest, grouped: picture, sound, subtitles and output. Changing
  anything turns the preset into **Custom**; **Save Current Settings as Preset…** keeps it.
- Each row shows a thumbnail, the file's resolution, codec, HDR, length and size; click the thumbnail to see
  every track. After converting it shows the new file and its size; an ⓘ lists anything worth knowing (HDR
  converted, black bars cropped, a track that had to change format, a smaller picture chosen to fit a size).
  Right-click a row to play or show the original or the converted video, or to convert only part of it
  (**Set Start and End…**).
- Originals are never changed or replaced: output goes to a hidden temporary file next to its destination and is
  moved into place when finished; a name that would replace an original or another file in the batch gets a
  number ("Film 2.mp4"). Stopping leaves no half-written files.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings.png">
  <img src="docs/screenshots/settings-dark.png" alt="Respool with four videos, among them a 4K HDR film, and the settings panel open on the 1080p Movie preset">
</picture>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/converted.png">
  <img src="docs/screenshots/converted-dark.png" alt="Four videos converted with 1080p Movie, Fast, each row showing the new size" width="74%">
</picture>

*The screenshots show generated test videos, in light or dark to match your theme.*

Respool's own code is open source under the GNU General Public License, version 3 or later (`LICENSE`).
Copyright (C) 2026 omso. The app carries its own build of FFmpeg, which is GPL v3 as a whole (see
[FFmpeg](#ffmpeg) below).

## Presets

| Group | Preset | What it makes |
| --- | --- | --- |
| Watch | **1080p Movie** | HEVC (x265) in an MP4, normal colour, every audio track as stereo AAC with clear dialogue, text subtitles kept. A two-hour film comes out at about 1.5–4 GB. |
| | **1080p Movie, Fast** | The same with Apple's hardware encoder: several times faster, files about a third bigger. |
| | **720p Movie, Small** | For small screens and little space: about 0.7–1.5 GB for two hours. |
| | **1080p Movie, Surround** | For a TV or media server: MKV, HDR kept unless set otherwise, 5.1 E-AC-3 sound and every subtitle, picture subtitles included. |
| | **Same Size, Smaller File** | Keeps the resolution and frame rate and re-encodes as HEVC. Phone videos usually shrink to a third or less. |
| Share | **Messaging** | 720p H.264 at up to 30 fps, one audio track: plays on every phone and starts at once. About 5–15 MB a minute. |
| | **Under 10 MB**, **Under 16 MB**, **Under 25 MB** | H.264 that fits the size (Discord's free limit, WhatsApp's, most email). Long clips get a smaller picture so they still look clean. |
| | **Animated GIF** | Silent, looping, 360p at up to 15 fps. Best for a few seconds. |
| Web | **Streaming Quality** | Like YouTube's 1080p: H.264 with the bit rate capped at 6 Mbps so it streams smoothly. About 20–35 MB a minute. |
| | **Streaming Quality, AV1** | Like YouTube's AV1 streams: about half the size of H.264 for the same look, for recent devices and browsers. |
| | **Upload Master** | High-quality H.264 at the original size, for YouTube or Vimeo to re-encode. Large. |
| Edit and Keep | **ProRes for Editing** | ProRes 422 with uncompressed sound in a MOV, for Final Cut, Premiere or DaVinci Resolve. |
| | **Change Container Only** | Copies picture and sound untouched into a new container: seconds instead of hours. Text subtitles are converted to fit; sound a container can't hold is converted, with a note. |
| | **Sound Only** | The main audio track as AAC in an M4A file. |

The sizes are estimates: grainy or fast-moving films come out larger at the same quality. Videos are never
enlarged, and portrait videos fit the same box turned (a 1080p preset makes a phone's portrait clip 1080×1920).

**A 4K HDR film with Atmos sound, for a tablet**: use **1080p Movie**. The picture becomes 1080p HEVC in
normal colour (HDR is tone-mapped, so it looks right on any screen), each audio track becomes stereo AAC mixed so
voices stay clear, and text subtitles are kept. Turn on **Crop black bars** in Settings to drop letterboxing.
Encoding a full film with x265 takes a while (often about as long as the film or longer, depending on the Mac);
**1080p Movie, Fast** uses the Mac's media engine and finishes several times sooner, at the cost of a somewhat
larger file.

## What it can do

### Picture

- **Codecs**: H.264 (x264 or Apple's encoder), HEVC (x265 or Apple's encoder, tagged `hvc1` so Apple devices play it),
  AV1 (SVT-AV1), ProRes 422 Proxy/LT/422/HQ (Apple's encoder), GIF (two-pass palette), or copy untouched.
- **Rate control**: constant quality (five levels from Best to Smallest, or the encoder's own number), a target
  size, or an average bit rate; in quality mode an optional cap for streaming. Fitting a size uses two-pass
  encoding with x264 and x265, keeps audio to at most a fifth of the budget, picks a smaller picture when the
  bit rate would be too low for the resolution, and tries again with less if a video still comes out too large.
- **Speed**: faster, balanced or smaller (the encoder preset).
- **Resolution** (2160p to 360p, or the same), **frame rate** (60 to 10 fps, or the same; a lower rate is only used
  when it divides evenly or the source is faster than it), **10-bit colour** for HEVC and AV1.
- **HDR**: HDR10 and HLG are converted to normal colour (SDR) with tone mapping by default, or kept (HEVC and AV1,
  10-bit, with the colour tags and mastering information). Dolby Vision files are kept or converted through their
  HDR10 layer.
- **Crop black bars**: samples a few moments of the video and keeps everything that's ever lit.
- **Deinterlace** (automatic for interlaced sources) and **reduce noise** (light, medium, strong).
- **Decode with Apple hardware**: reads H.264 and HEVC with the Mac's media engine. If that fails, the video is read
  in software instead, with a note. A conversion that stops getting further for two minutes is stopped rather than
  left waiting.

### Sound

- **Codecs**: AAC (Apple's encoder), Opus, AC-3, E-AC-3, FLAC, uncompressed PCM, or copy untouched.
- **Tracks**: every track, the main one, or the languages you name; leave out commentary. Track names say what
  they are ("English · Stereo · AAC"), and named tracks ("Director's Commentary") keep their names.
- **Channels**: the same, up to 5.1, stereo or mono. **Clear dialogue** mixes surround to stereo with the centre
  channel (voices) at full level and the rest lower. **Even out the volume** narrows the gap between whispers and
  explosions (EBU R128 loudness normalization).
- Dolby TrueHD/Atmos, DTS and other tracks a container can't hold are converted (for example to AAC 5.1 in an MP4),
  with a note.

### Subtitles and the rest

- **Subtitles**: keep all, none or the languages you name. Text subtitles become `mov_text` in MP4/MOV and WebVTT in
  WebM; picture subtitles (Blu-ray PGS, DVD) stay in MKV, or **Burn into picture** puts forced or the first picture
  subtitles into the video.
- **Chapters**, the title and other information, and the original file dates are kept unless turned off.
- **Containers**: MP4, MKV, MOV, WebM, GIF and M4A (sound only). MP4s are written with the index at the start, so
  they start playing before they've fully downloaded.
- **File names**: a pattern with `{name}`, `{preset}`, `{resolution}`, `{codec}` and more.
- **Convert at once**: one video at a time by default (encoders already use every core), up to four.

Respool reads whatever FFmpeg reads: MKV, MP4, MOV, AVI, WebM, MPEG-TS/M2TS, WMV, FLV, DVD VOB and more, with H.264,
HEVC, AV1, VP9, VP8, MPEG-2, MPEG-4, ProRes, DNxHD and others.

## FFmpeg

Respool does its work with `ffmpeg` and `ffprobe`, which it carries in `Contents/Helpers`. They are built from
unmodified official sources by `scripts/build-ffmpeg.sh`: FFmpeg 9.1 with x264, x265 (8- and 10-bit), SVT-AV1 4.3.0,
dav1d 1.5.5, zimg 3.0.6 and Opus 1.6.1, every library linked in statically, universal (Apple silicon and Intel).
They have no network access, capture devices or player. `ffprobe`, which only reads files, is a second, smaller
build without encoders.

x264 and x265 are under the GNU GPL version 2 or later, which makes the FFmpeg build GPL v3. SVT-AV1 is under the
BSD 3-Clause Clear licence with the Alliance for Open Media patent licence, dav1d and Opus under BSD licences,
zimg under the WTFPL. The app carries every licence and `FFmpeg-SOURCES.txt` (the exact versions, checksums and
configure flags) in `Contents/Resources/Licenses`.

## Build and run

```sh
./build.sh                       # builds build/Respool.app (universal, ad-hoc signed, local use)
open build/Respool.app
```

Requires macOS 26 (Liquid Glass) and Xcode 26 or newer; the script uses Xcode's toolchain. The first build also
builds FFmpeg (about 20–30 minutes, a 60 MB download) and needs these from Homebrew:

```sh
brew install nasm pkgconf meson cmake ninja autoconf automake libtool
```

The FFmpeg build is kept in `~/Library/Caches/Kitedrake/respool-ffmpeg` (`RESPOOL_FFMPEG_CACHE` moves it), so later
builds reuse it. The icon is drawn by `icon/make_icon.swift` as an Icon Composer document, a near-black tile in light
and dark mode alike (`icon/AppIcon.icon`); run `icon/make-icns.sh` to rebuild it and compile it into
`Resources/Assets.car`.

### With omso Builder

The repository describes its build in `omso-build.json`: `build.sh`, the engine tests (`test.sh`), then
`Respool --self-test`, which makes a short HDR "film" (MKV, letterboxed, a 7.1, a 5.1 and a commentary track,
subtitles, chapters) and a portrait phone clip, converts them with the presets and checks the results.
**Build & Install** copies `Respool.app` into `/Applications/omso`.

Command line (same engine, no window):

```sh
build/Respool.app/Contents/MacOS/Respool --convert FILE|FOLDER… [--preset ID] [--out FOLDER] [options]
build/Respool.app/Contents/MacOS/Respool --convert "Film.mkv" --preset movie-1080p --crop --out ~/Movies/Tablet
build/Respool.app/Contents/MacOS/Respool --convert Clip.mov --preset under-16 --start 0:12 --end 0:47
build/Respool.app/Contents/MacOS/Respool --convert ~/Videos --video av1 --quality small --resolution 720 --tracks eng --subs none
build/Respool.app/Contents/MacOS/Respool --convert Film.mkv --dry-run   # print the ffmpeg commands instead of running them
build/Respool.app/Contents/MacOS/Respool --info FILE…        # every track
build/Respool.app/Contents/MacOS/Respool --presets           # preset IDs
build/Respool.app/Contents/MacOS/Respool --self-test FOLDER
build/Respool.app/Contents/MacOS/Respool --help              # every option
```

## Updates and releases

Released copies update themselves with [Sparkle](https://sparkle-project.org) 2.10.1 (pinned in
`Package.swift`). A plain `./build.sh`, and omso Builder's builds, have no update feed: they never check for
updates and show no update menu items. A release build gets its feed and key from the environment:

| Variable | What it does |
| --- | --- |
| `UPDATE_FEED_URL` | the update feed, `<site>/updates/respool/appcast.xml` |
| `UPDATE_PUBLIC_KEY` | the EdDSA public key; an update signed with any other key is refused |
| `SIGN_IDENTITY` | codesign identity: a Developer ID for releases (default: ad-hoc) |

To release: bump `VERSION` and push it, then push an annotated tag whose message is the release notes, one note per
line:

```sh
git tag -a v1.2.3 -m "First note" -m "Second note" && git push origin v1.2.3
```

The Release workflow (`.github/workflows/release.yml`) runs `scripts/release-ci.sh` on a GitHub Mac: it builds with
the update feed, runs the tests and the self-test, signs and notarizes the app when the Apple secrets are set, signs
the update when `SPARKLE_PRIVATE_KEY` is set, and publishes a GitHub release with the zip, `update.json` and
`Respool-<version>-FFmpeg-sources.tar` (a pre-release until it's notarized). kitedrake.com then lists it for download
and, once it's signed and notarized, in the update feed. A push to `main` that changes the workflow or the scripts
does a dry run without publishing. `scripts/release-ci.sh` is the same file in every Kitedrake app repository:
change all copies together.

Before that, the workflow needs FFmpeg: the first run after `scripts/build-ffmpeg.sh` changes builds it on the
runner from the pinned sources (about 25 minutes on GitHub's Macs) and keeps it in the Actions cache, so later runs
skip it. GitHub drops cache entries no run has used for 7 days, so a release after a quiet week builds FFmpeg again.

`FFmpeg-sources.tar` holds every source the FFmpeg build used, exactly as downloaded (Git sources without their
history), with `SOURCES.txt` and `build-ffmpeg.sh`: what the GPL asks to be offered with the app.

## Tests

```sh
./test.sh                        # builds FFmpeg if needed, then xcrun swift test; extra arguments are passed on
```

The tests generate their own videos in temporary folders and check: reading tracks, HDR, rotation and Dolby
Vision from ffprobe's output; the ffmpeg commands each preset plans for a 4K HDR film with Atmos, E-AC-3,
commentary and picture subtitles and for a rotated 60 fps phone clip (scaling, tone mapping, cropping, frame rates,
track selection and names, downmixing, subtitle handling, burn-in, size budgets, trimming); file naming and
collisions; settings and preset storage; and real conversions with the bundled tools (a 1080p conversion, fitting a
size, and stopping mid-way leaving no files); which videos go to Apple's hardware decoder; and a stuck ffmpeg being
stopped. Those last ones are skipped unless `RESPOOL_FFMPEG_DIR` points at the
tools, which `test.sh` does.

## Known limits

- Text subtitles (SRT, ASS) can't be burned into the picture (the build has no libass); they're kept as a track
  instead, with a note. Picture subtitles can be burned in.
- Dolby Vision profile 5 (no HDR10 layer underneath, common in streaming rips) is converted through its base layer
  and its colours can look off. Profiles 7 and 8 convert correctly through their HDR10 layer.
- Tone mapping uses one curve (Hable) for every film; very bright or very dark HDR masters may look a little flat.
- AV1 is encoded in software only (Apple's media engine has no AV1 encoder).
- On Intel Macs, Apple's hardware encoder takes a bit rate rather than a quality, so its sizes vary more.
- The app is about 130 MB, most of it FFmpeg.

## Layout

```text
Sources/RespoolCore/          engine, no UI
  Tools.swift               finding and running ffmpeg and ffprobe
  MediaInfo.swift           what ffprobe says about a file: tracks, HDR, rotation, chapters
  Settings.swift            every setting, its choices and storage
  Presets.swift             built-in and saved presets
  Planner.swift             settings + file → the ffmpeg command (picture, sound, subtitles, size budget)
  Converter.swift           running it: progress, two-pass, size retries, cropping detection, moving into place
  OutputPlanner.swift       output names and folders, collisions, folder scanning
Sources/Respool/              SwiftUI app: list, bar, settings, command line, self-test, snapshots, updates
Tests/RespoolCoreTests/       generated fixtures and engine tests
scripts/build-ffmpeg.sh     the FFmpeg build, and the archive of its sources
scripts/release-ci.sh       build, test and pack a release (shared by the Kitedrake apps)
.github/workflows/          the Release workflow
```
