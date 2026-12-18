# Sunlo

A personal iPhone app for YouTube videos: transcribe (Hindi, English, or mixed), listen as audio with the screen locked, track channels with a manual Refresh, and send transcripts to Claude to summarise or debate.

Free throughout: built on GitHub's free cloud Macs, installed with Sideloadly and a free Apple ID.

**Start here:** [docs/PHASE-0-SETUP.md](docs/PHASE-0-SETUP.md)

## Phases
- [x] **0.** Install pipeline (blank app on the phone)
- [x] **1.** Single-video transcription ([how to test](docs/PHASE-1-TEST.md))
- [ ] **2.** Audio player, saving, sleep timer
- [ ] **3.** Channel tracking with Refresh
- [ ] **4.** Send to Claude (summary and debate)

## How it's put together
- `project.yml`: describes the Xcode project (XcodeGen builds it on the cloud Mac)
- `Sunlo/`: the app's Swift code and images
- `.github/workflows/build.yml`: the free cloud build that produces `Sunlo.ipa`
- `tools/make_icon.py`: draws the placeholder app icon

## Licence
Sunlo's own code is open source under the [MIT licence](LICENSE).

It uses these libraries, which keep their own licences:
- [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift): MIT
- [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit): MIT
- [LAME](https://lame.sourceforge.io) (MP3 encoder, via [LAME-xcframework](https://github.com/BB9z/LAME-xcframework)): LGPL
