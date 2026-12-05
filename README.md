# Pair v4: private encrypted messenger for Alien 👽 and Square 🟪

Home screen: your chat (unread count, last message, online dot), the Miss you buzz button,
and Instants (24-hour photos with Bright / Glow / B&W filters and captions).
Miss you: vibrates the other phone in a pattern. Ready-made patterns, or record your own by tapping.
New messages can vibrate in a pattern too (Settings > Vibrations).
Chat: photos and camera, voice notes, stickers, emoji keyboard, replies, reactions, edit / delete,
links, read ticks, typing dots, online / last seen, 6 themes, text size, Face ID lock.
Vibrations work while Pair is open (iOS doesn't let apps vibrate while closed).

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
