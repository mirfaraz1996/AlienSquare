// Pair server: one private chat room on Cloudflare (Workers + Durable Objects, free plan).
// The server never sees message text: phones send already-encrypted "body" strings.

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
    if (req.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected WebSocket", { status: 426 });
    }
    const url = new URL(req.url);
    const user = url.searchParams.get("user") || "?";
    const since = Number(url.searchParams.get("since") || 0);

    const [client, server] = Object.values(new WebSocketPair());
    this.state.acceptWebSocket(server, [user]); // hibernation API: free + cheap

    // Catch the phone up on everything it missed, in chunks (WebSocket messages max out at 1 MB).
    const reads = Object.fromEntries(await this.state.storage.list({ prefix: "read:" }));
    let batch = [], size = 0;
    const flush = () => { server.send(JSON.stringify({ t: "history", rows: batch, reads })); batch = []; size = 0; };
    for (const r of this.sql.exec("SELECT id, sender, ts, body FROM ev WHERE id > ? ORDER BY id", since)) {
      if (size + r.body.length > 700000 && batch.length) flush();
      batch.push(r); size += r.body.length;
    }
    flush();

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
    }
  }

  webSocketClose(ws, code) { try { ws.close(code, "bye"); } catch {} }

  broadcast(obj, except) {
    const s = JSON.stringify(obj);
    for (const w of this.state.getWebSockets()) {
      if (w !== except) { try { w.send(s); } catch {} }
    }
  }

  // Push via the free Bark app to whoever isn't connected. No message text is sent.
  async notifyOffline(sender) {
    let keys = {};
    try { keys = JSON.parse(this.env.BARK_KEYS || "{}"); } catch {}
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
    const authed = !!env.AUTH_TOKEN && url.searchParams.get("token") === env.AUTH_TOKEN;
    if (url.pathname === "/check") {
      // Lets the app tell "wrong phrase" apart from "server unreachable".
      if (!env.AUTH_TOKEN) return new Response("AUTH_TOKEN secret is not set on the server", { status: 503 });
      return authed ? new Response("ok") : new Response("Unauthorized", { status: 401 });
    }
    if (url.pathname !== "/ws") return new Response("Pair server is running");
    if (!authed) return new Response("Unauthorized", { status: 401 });
    const room = env.ROOM.get(env.ROOM.idFromName("main"));
    return room.fetch(req);
  },
};
