# Pair v1: private encrypted messenger for two

What works in v1: live text chat, photos, offline sending, saved chats, sent/read ticks, typing indicator, reply (long-press or swipe right),
emoji reactions (long-press, or double-tap for ❤️), emoji picker, 5 themes, end-to-end encryption,
and "new message" alerts through the free Bark app.

## 1. Server (Cloudflare, free)
Needs Node.js installed.
```
cd server
npx wrangler login
npx wrangler deploy                      # prints https://pair-server.<you>.workers.dev
```
Pick ONE long secret phrase you'll both type into the app. Then make its server token:
```
node -e "console.log(require('crypto').createHash('sha256').update('auth:'+process.argv[1]).digest('hex'))" "your long secret phrase"
npx wrangler secret put AUTH_TOKEN       # paste the hex it printed
```
Open the workers.dev URL in a browser: it should say "Pair server is running".

## 2. Build the app (GitHub, no Mac needed)
1. Create a GitHub repo and upload this whole folder (including `.github/`).
2. Change `com.yourname` in `ios/project.yml` to something of yours.
3. Go to Actions → "Build unsigned IPA" → it runs on every push (or press "Run workflow").
4. When it finishes, download `Pair-ipa` from the run's page and unzip it → `Pair.ipa`.

## 3. Install on both iPhones
- Sideloadly: connect iPhone → drag `Pair.ipa` in → sign in with your Apple ID → Start.
- On the phone: Settings → General → VPN & Device Management → trust your Apple ID.
  (iOS 16+: also turn on Settings → Privacy & Security → Developer Mode.)
- 7-day expiry: install SideStore to refresh on the phone itself, or use Sideloadly's auto-refresh.
  Re-signing keeps your data, just don't delete the app.

## 4. First launch (on each phone)
Server URL, your name, their name (must match exactly on both phones), and the SAME secret phrase.

## 5. Notifications (optional)
Install **Bark** from the App Store on both phones and copy each one's URL (like `https://api.day.app/AbCd...`).
```
npx wrangler secret put BARK_KEYS
{"Ali":"https://api.day.app/KEY1","Sara":"https://api.day.app/KEY2"}
```
Alerts say only "New message from Ali", never the text. Tapping opens Pair.

## v1 limits (next versions)
- Photos are shrunk to fit one message (about 380 KB max). Voice notes and calls come later.
- Chats are cached on the phone, and messages typed offline send automatically when you reconnect.
- The key comes from your phrase, so use a long one that can't be guessed.
