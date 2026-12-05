// Pair server v2: one private chat room on Cloudflare (Workers + Durable Objects, free plan).
// The server never sees message text or photos: phones send already-encrypted "body" strings.

export class ChatRoom {
  constructor(state, env) {
    this.state = state;
    this.env = env;
    this.sql = state.storage.sql;
    this.sql.exec(
      "CREATE TABLE IF NOT EXISTS ev (id INTEGER PRIMARY KEY AUTOINCREMENT, sender TEXT, ts INTEGER, body TEXT, tmp TEXT UNIQUE)"
    );
  }

  async fetch(req) {
    const u = new URL(req.url);

    // Login. The token is a one-way hash made on the phone; it can't be turned back into the key.
    // AUTH_TOKEN in Cloudflare (optional) wins. Otherwise the first phone to connect sets it.
    const token = u.searchParams.get("token") || "";
    if (!/^[0-9a-f]{64}$/.test(token)) return new Response("Unauthorized", { status: 401 });
    let expected = this.env.AUTH_TOKEN || (await this.state.storage.get("authToken"));
    if (!expected) {
      await this.state.storage.put("authToken", token);
      expected = token;
    }
    if (token !== expected) return new Response("Unauthorized", { status: 401 });
    if (u.pathname === "/check") return new Response("ok");

    if (req.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected WebSocket", { status: 426 });
    }
    const user = (u.searchParams.get("user") || "?").slice(0, 32);
    const since = Number(u.searchParams.get("since") || 0);

    const [client, server] = Object.values(new WebSocketPair());
    this.state.acceptWebSocket(server, [user]); // hibernation API: stays free while idle

    // Catch the phone up on everything it missed, in chunks (WebSocket messages max out at 1 MB).
    const reads = Object.fromEntries(await this.state.storage.list({ prefix: "read:" }));
    let batch = [], size = 0;
    const flush = () => { server.send(JSON.stringify({ t: "history", rows: batch, reads })); batch = []; size = 0; };
    for (const r of this.sql.exec("SELECT id, sender, ts, body FROM ev WHERE id > ? ORDER BY id", since)) {
      if (size + r.body.length > 700000 && batch.length) flush();
      batch.push(r);
      size += r.body.length;
    }
    flush();
    await this.presence();

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, data) {
    let m;
    try { m = JSON.parse(data); } catch { return; }
    const [user] = this.state.getTags(ws);

    if (m.t === "ev" && typeof m.body === "string" && m.body.length < 900000) {
      const tmp = typeof m.tmp === "string" ? m.tmp.slice(0, 64) : null;
      // Same message resent after a dropped connection? Just confirm it again.
      const dup = tmp ? this.sql.exec("SELECT id, ts FROM ev WHERE tmp = ?", tmp).toArray()[0] : null;
      if (dup) {
        ws.send(JSON.stringify({ t: "ev", row: { id: dup.id, sender: user, ts: dup.ts, body: m.body }, tmp }));
        return;
      }
      const ts = Date.now();
      const { id } = this.sql
        .exec("INSERT INTO ev (sender, ts, body, tmp) VALUES (?, ?, ?, ?) RETURNING id", user, ts, m.body, tmp)
        .one();
      this.broadcast({ t: "ev", row: { id, sender: user, ts, body: m.body }, tmp });
      if (m.notify) await this.notifyOffline(user);
    } else if (m.t === "read" && Number.isInteger(m.upTo)) {
      await this.state.storage.put("read:" + user, m.upTo);
      this.broadcast({ t: "read", from: user, upTo: m.upTo }, ws);
    } else if (m.t === "typing") {
      this.broadcast({ t: "typing", from: user }, ws);
    } else if (m.t === "bark" && typeof m.url === "string") {
      // Notification address set from the app's Settings (no Cloudflare dashboard needed).
      if (m.url === "") await this.state.storage.delete("bark:" + user);
      else if (/^https:\/\/\S+$/.test(m.url) && m.url.length < 300) {
        await this.state.storage.put("bark:" + user, m.url.replace(/\/+$/, ""));
      }
    }
  }

  async webSocketClose(ws, code) {
    try { ws.close(code, "bye"); } catch {}
    await this.wentAway(ws);
  }
  async webSocketError(ws) {
    try { ws.close(1011, "error"); } catch {}
    await this.wentAway(ws);
  }
  async wentAway(ws) {
    const [user] = this.state.getTags(ws);
    await this.state.storage.put("seen:" + user, Date.now());
    await this.presence(ws);
  }

  // Who's online right now, and when everyone was last seen.
  async presence(except) {
    const online = [...new Set(this.state.getWebSockets()
      .filter((w) => w !== except)
      .map((w) => this.state.getTags(w)[0]))];
    const seen = Object.fromEntries(await this.state.storage.list({ prefix: "seen:" }));
    this.broadcast({ t: "presence", online, seen }, except);
  }

  broadcast(obj, except) {
    const s = JSON.stringify(obj);
    for (const w of this.state.getWebSockets()) {
      if (w !== except) { try { w.send(s); } catch {} }
    }
  }

  // Alert through the free Bark app to whoever isn't connected. Never includes message text.
  async notifyOffline(sender) {
    const keys = {};
    try { Object.assign(keys, JSON.parse(this.env.BARK_KEYS || "{}")); } catch {}
    for (const [k, v] of await this.state.storage.list({ prefix: "bark:" })) keys[k.slice(5)] = v;
    const online = new Set(this.state.getWebSockets().map((w) => this.state.getTags(w)[0]));
    for (const [name, barkUrl] of Object.entries(keys)) {
      if (name === sender || online.has(name)) continue;
      const u = `${barkUrl}/Pair/${encodeURIComponent("New message from " + sender)}?url=pair://&group=Pair`;
      try { await fetch(u); } catch {}
    }
  }
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (url.pathname !== "/ws" && url.pathname !== "/check") return new Response("Pair server v2 is running");
    return env.ROOM.get(env.ROOM.idFromName("pair-v2")).fetch(req);
  },
};
