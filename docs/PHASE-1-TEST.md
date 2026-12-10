# Phase 1: install and test transcription

## 1. Get the new app onto your iPhone

1. Open https://github.com/ujjwalkocher974-spec/Sunlo/releases/latest and download **Sunlo.ipa** (or use the copy Claude puts in your Downloads folder).
2. Plug your iPhone into the laptop and unlock it.
3. Open **Sideloadly**. Click the IPA icon and pick the new `Sunlo.ipa`.
4. Click **Start**. Type your Apple ID password and code if it asks.
5. When it says **Done**, open Sunlo on the phone. Your old copy is replaced; nothing else changes.

## 2. Test 1: a video with YouTube captions (fast, no download)

1. In the YouTube app, open an English news video, tap **Share → Copy link**.
2. In Sunlo's **Transcribe** tab, tap the paste button (clipboard icon) next to the link box.
3. Pick **English** and tap **Transcribe**.
4. In a few seconds you should see the transcript. Under the title it says **YouTube captions** or **YouTube auto-captions**.
5. Tap any time (like `2:15`). The audio should start playing from that moment.
6. Tap the copy icon (top right), then paste into Notes to check.
7. Tap **⋯ → Export as TXT file → Save to Files**.

## 3. Test 2: on-iPhone transcription (one-time model download)

1. Connect to **Wi-Fi**.
2. Paste a Hindi + English (Hinglish) video link, pick **Hindi + English**, tap **Transcribe**.
3. Sunlo asks to download the speech model (≈ 632 MB). Tap **Download**. Keep Sunlo open; this happens only once.
4. It then shows "Preparing the speech model…". **The first time can take several minutes** while the iPhone optimises the model for its chip. Later runs start quickly.
5. Then it downloads the audio and transcribes. Rough speed: a 10-minute video takes about 1–3 minutes. Keep Sunlo open; the screen stays on.
6. Check the script: Hindi words in देवनागरी, English words in English letters.

## 4. Library and Settings

- **Library** tab: every transcript is saved here. Swipe left on one to delete it. The top shows storage used.
- **Library → ⚙︎ (gear) → Speech model**: switch between **Turbo** and **Maximum accuracy**, download or delete models.
- On any transcript: **⋯ → Transcribe again…** redoes it on the iPhone (for example, with the other model).

## Tell Claude

- Which videos worked, and which didn't (paste the link and the message you saw).
- Any words in the wrong script in mixed mode (for example, an English word written in Hindi letters).
- How long the on-iPhone transcription took for a video of a known length.
