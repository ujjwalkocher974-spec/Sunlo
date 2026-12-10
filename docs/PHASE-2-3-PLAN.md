# Phase 2 and Phase 3 plan

Prepared 10 Dec 2026. Everything here is free; nothing needs a paid account or server.

## Already done (built early in 0.3–0.4)

- Audio saved on the phone, so playback starts instantly and timestamps jump exactly
- Keeps playing with the screen off, plus lock-screen and Control Center controls (play/pause, ±15 s, slider)
- No autoplay: when a video ends, playback stops
- Saved audio visible in the Files app (On My iPhone → Sunlo → Audio)
- Storage shown in Settings, with delete per video and "delete all"

## Build order (your choice)

Phase 2 → you test it on the phone → Phase 3 → you test → Phase 4.

## Phase 2: Listen (audio player)

### Listen tab
- Paste a YouTube link, then Sunlo saves the audio and opens the player. No transcript needed.
- **Recently played** list, showing where you stopped in each video. Tap to resume from that point.
- **Saved audio** list with sizes. Swipe to delete.

### Full player screen
- Big thumbnail, title and channel, a slider, and ±15 s buttons.
- **Speed:** 0.75×, 1×, 1.25×, 1.5×, 1.75×, 2×. The voice pitch stays natural. The lock screen shows the speed too.
- **Sleep timer**, shown only for videos longer than 20 minutes: 20, 30, 40 or 50 minutes, 1 hour, or end of video. The sound fades out gently over the last 10 seconds instead of cutting off.
- Pauses when headphones are unplugged and after phone calls, the way Apple Music does.

### Mini player
- A small glass "now playing" bar sits above the tabs on every screen. Tap it to open the full player.

### Save to Files
- **Original M4A:** a copy of what YouTube sends, about 1 MB per minute. Instant.
- **MP3 320 kbps:** converted on the phone with LAME, the standard free MP3 encoder. It takes roughly 30–60 seconds per hour of audio, and the file is about 2.4 MB per minute.
  - **Honest note:** YouTube's audio is about 130 kbps to begin with. MP3 320 is bigger and works with almost everything, but it can't sound better than the original. M4A will be the default; MP3 is there when a device needs it.

## Phase 3: Channels

### Adding channels
- Paste any channel link: `@handle`, `/channel/…`, `/c/…`, `/user/…`, or even a video link, which adds that video's channel.
- Sunlo finds the channel's ID, name and picture. *(Checked today: works.)*
- Swipe a channel to remove it.

### Refresh (only when you tap it, never in the background)
1. Sunlo reads each channel's public RSS feed, which shows its latest 15 uploads. No YouTube API, no key.
   - *Checked today: feeds work.*
   - YouTube's feeds have had on-and-off outages since Dec 2025. If a feed fails, Sunlo tries the channel's uploads playlist feed, then the channel's Videos page.
2. For new videos, it fetches the length from each video's page. RSS doesn't include it.
3. Refreshing **never** transcribes or downloads audio.

### The list
- Videos uploaded since your last refresh, newest first, marked **NEW**. Older ones stay below under "Earlier".
- Each video shows its thumbnail, title, channel, upload time ("3 h ago") and length.
- Each has three buttons:
  - **Transcribe:** uses the normal flow (captions, then Gemini, then iPhone).
  - **Audio:** opens it in the Listen player.
  - **AI summary:** opens the chat from Phase 4.
- **Shorts are hidden** (your choice).
- Known limit: if a channel posts more than 15 videos between refreshes, only the latest 15 show up. The Videos-page fallback can reach about 30.

## Phase 4 (for reference): Ask about the video + Send to Claude

**Your decision (10 Dec):** the AI summary button opens a chat. You ask a question, and the answer comes from that video.

- **In-app chat**, powered by your free Gemini key:
  - Answers use the saved transcript and say when something isn't in the video.
  - Each answer cites timestamps like [12:40]. Tap one to play that moment.
  - Quick buttons: **Summary** (key points, facts, names, dates, figures for UPSC, and a takeaway, in English, Hindi or Hinglish) and **Debate** (argues the other side and pushes back on weak points).
  - If the video has no transcript yet, Sunlo makes one first.
- **Free limit:** each question uses one Gemini request. Chat will use the lighter Flash-Lite model, which has a much larger free daily limit (about 500 a day reported), so transcriptions keep the main model.
- **"Continue in Claude" button:** sends the transcript, the prompt and your chat so far to the Claude app through the share sheet, for longer debates.

## Still pending from Phase 1

- Live transcript while it's working
- A queue for 5–10 videos
- YouTube auto-captions option for mixed videos
- Test Gemini with your key

## Sources checked

- LAME as a Swift package: [BB9z/LAME-xcframework](https://swiftpackageregistry.com/BB9z/LAME-xcframework) (built OK for iOS on Xcode 27 RC, Sep 2026)
- RSS outages: [RSS-Bridge PR #5117](https://github.com/RSS-Bridge/rss-bridge/pull/5117), [n8n community thread](https://community.n8n.io/t/youtube-rss-feed-endpoint-returns-404-errors/241692)
