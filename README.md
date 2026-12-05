# Pair v8: private encrypted messenger for Alien 👽 and Square 🟪

Avatars: dress up your flat-style selves (hair, face, clothes, extras), pick a couple pose and place; synced.
Tabs: Us (home with your couple scene and days-together counter) · Moments · Dates · You.
Dates: shared calendar. Mark birthdays, anniversaries and trips with an emoji; repeat yearly;
countdowns ("12 days left"); reminders at 9 AM on both phones (work even when Pair is closed);
save photos on any day or attach them to a date (with Bright / Glow / B&W filters).
Chat: long-press for reactions, Reply, Copy, Edit, Save, Delete for me / everyone.
Photos, camera, voice notes, stickers, emoji keyboard, read ticks, typing, online / last seen,
Instants (24 h), Miss you buzz patterns, 6 themes, Face ID lock, stay connected in background.

## Setup happens once
Your setup is saved in the iPhone Keychain, which survives the weekly refresh and even a reinstall,
as long as you:
- always install with the SAME Apple ID in Sideloadly, and
- keep the bundle ID the same (`com.yourname.pair` in `ios/project.yml`; don't let Sideloadly change it).

## Server (Cloudflare)
Connected to GitHub with root directory `server`. Every push redeploys it.
No secrets needed: the first phone to connect sets the phrase.
Do NOT set AUTH_TOKEN or BARK_KEYS in Cloudflare (delete them if you added them earlier).

## App
1. Upload the contents of this folder to GitHub. Actions builds `Pair.ipa`.
2. Install with Sideloadly over the existing app on both phones.
3. Pick Alien or Square, type the same phrase twice on both phones. Done for good.
4. ⚙️ Settings: connection test, theme, notifications (Bark), switch person, server, log out.

Names and server address: `Config` at the top of `ios/App/Views.swift`.
