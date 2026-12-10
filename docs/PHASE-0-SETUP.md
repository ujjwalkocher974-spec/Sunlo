# Phase 0: Get Sunlo onto your iPhone

**Goal:** install an early, mostly empty version of the app on your iPhone. That proves the whole free pipeline works before any real features are built:

> Code in `C:\abc\Sunlo` → GitHub (a free cloud Mac builds the app) → Sideloadly on your laptop → your iPhone

**The GitHub part is already set up.** Your project lives at <https://github.com/ujjwalkocher974-spec/Sunlo>, and every time the code changes, it builds the app by itself.

You do sections B and C **once**. Section D is the weekly routine, and section E is how you get updates.

---

## A. Download the app file

1. Open <https://github.com/ujjwalkocher974-spec/Sunlo/releases/latest>.
2. Click **Sunlo.ipa** to download it. It lands in your **Downloads** folder.

(If that page says there are no releases yet, the build is still running. Check the **Actions** tab, where a yellow dot means building and a green tick means done.)

---

## B. Windows tools (one time, about 15 min)

Sideloadly is a free Windows app that signs Sunlo with your Apple ID and puts it on your iPhone. It needs Apple's iTunes and iCloud to talk to the phone.

1. **Install iTunes and iCloud, the versions from Apple's website, not the Microsoft Store.**
   The Microsoft Store versions often don't work with Sideloadly.
   - Go to <https://sideloadly.io>. Its download section links to the correct Apple downloads. Use those links.
   - If you already have the Microsoft Store versions, uninstall them first (Settings → Apps → Installed apps).
2. **Install Sideloadly.**
   - Download it **only from <https://sideloadly.io>**. Many lookalike sites exist, and some bundle unwanted software.
   - Install it the way you'd install any Windows program.
3. **(Recommended) Make a separate free Apple ID** just for signing, at <https://account.apple.com>. You'll type its password into Sideloadly, so it's safer not to use your main Apple ID.

---

## C. Put the app on your iPhone (one time, about 15 min)

1. **Connect the phone.** Plug the iPhone into the laptop with a USB-C cable and unlock it.
   If the phone asks **"Trust This Computer?"**, tap **Trust** and enter your passcode.
2. **Open Sideloadly.** Your iPhone's name should appear in the device box near the top.
   If it doesn't appear, check that iTunes from Apple's site is installed (B1), unplug and replug the cable, and keep the phone unlocked.
3. **Start the install.**
   - In the Apple ID / Apple account box, type the Apple ID email you're using.
   - **Drag `Sunlo.ipa`** from your Downloads folder onto Sideloadly's big IPA icon on the left (or click that icon and pick the file).
   - Click **Start**.
   - When Sideloadly asks for your Apple ID **password**, type it in yourself. If Apple sends a 6-digit code to your devices, type that in too.
   - Wait for the log at the bottom to say **Done**.
4. **Turn on Developer Mode** (iPhones need this for sideloaded apps).
   - On the iPhone: **Settings → Privacy & Security**, scroll to the bottom → **Developer Mode** → turn it **on**.
   - The phone asks to restart. Tap **Restart**.
   - After the restart, a pop-up asks you to confirm. Tap **Turn On** and enter your passcode.
   - *The Developer Mode option only appears after the first sideload attempt, so do step 3 first.*
5. **Trust your Apple ID on the phone.**
   - **Settings → General → VPN & Device Management.**
   - Under **Developer App**, tap your Apple ID email → **Trust "…"** → **Trust**.
6. **Open Sunlo.** 🎉
   - You should see the orange wave icon and four tabs: Transcribe, Listen, Channels, Library.
   - On the **Transcribe** tab, a card at the bottom shows **"Installed and working"**, the **build number**, and the **date you must re-sign by**.

### Phase 0 checklist

- [ ] The app opens without crashing
- [ ] All four tabs switch correctly
- [ ] The card shows a build number and a "Re-sign by" date about 7 days from now
- [ ] The icon looks right on the Home Screen
- [ ] It looks right in both light and dark mode (Settings → Display & Brightness)

---

## D. Every week: re-sign (about 2 min)

A free Apple ID signature lasts **7 days**. After that, the app won't open until you re-sign it. **Your transcripts and audio are kept.** Re-signing doesn't delete anything.

1. Plug the phone into the laptop and open Sideloadly.
2. Drag the **same or newest** `Sunlo.ipa` onto it and click **Start**.

The card on the Transcribe tab shows the deadline, and it turns orange when 2 days or fewer are left.

**Free Apple ID limits:** at most 3 sideloaded apps on the phone at once, and up to 10 new app IDs per week. Sunlo uses one.

---

## E. Getting a new version

1. When I finish something, I send the code to GitHub and it builds by itself (about 5–10 min).
2. Download the newest **Sunlo.ipa** from the Releases link in section A.
3. Install it with Sideloadly the same way as in C3. It replaces the old app and **keeps your data**.
4. Check the build number on the card. It should match the newest Release.

---

## Common problems

| Problem | Fix |
|---|---|
| Sideloadly doesn't see the iPhone | Install iTunes from Apple's site (not the Microsoft Store), unlock the phone, tap Trust, try another cable or port |
| "Maximum number of apps" error | Free Apple IDs allow 3 sideloaded apps. Delete one you don't use. |
| App icon appears, but tapping it says "Untrusted Developer" | Do step C5 |
| App opens and closes straight away | Developer Mode is off (C4), or the 7 days ran out (do D) |
