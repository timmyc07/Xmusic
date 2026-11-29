import { createServer } from "node:http";
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { mkdirSync } from "node:fs";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { DatabaseSync } from "node:sqlite";
import { parseExport, resolveTrack, radio } from "./library.js";

import { pastedPlaylist, importYoutube } from "./import.js";
import * as accounts from "./accounts.js";
const token = process.env.XMUSIC_TOKEN;
if (!token) throw Error("缺少 XMUSIC_TOKEN");
mkdirSync("data", { recursive: true });
const db = new DatabaseSync("data/xmusic.sqlite");
db.exec(
  "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS objects (kind TEXT, id TEXT, value TEXT NOT NULL, PRIMARY KEY(kind,id))",
);
const put = db.prepare("INSERT OR REPLACE INTO objects VALUES(?,?,?)");
const save = (kind, id, value) => put.run(kind, id, JSON.stringify(value));
const get = (kind, id) =>
  JSON.parse(
    db.prepare("SELECT value FROM objects WHERE kind=? AND id=?").get(kind, id)
      ?.value ?? "null",
  );
const all = (kind) =>
  Object.fromEntries(
    db
      .prepare("SELECT id,value FROM objects WHERE kind=? ORDER BY rowid")
      .all(kind)
      .map((r) => [r.id, JSON.parse(r.value)]),
  );
const config = () => get("admin", "config") ?? { url: "", bitrate: 128 };
function state() {
  const songs = Object.values(all("song")),
    mappings = all("match"),
    onlineMappings = all("onlineMatch"),
    automatic = all("automatic");
  const playlists = Object.values(all("playlist")).map((p) => ({
    ...p,
    tracks: p.tracks.map((t) => ({
      ...t,
      ...resolveTrack(t, songs, mappings[t.key]),
      online:
        onlineMappings[t.key] ??
        (mappings[t.key] ? null : automatic[t.key]?.song) ??
        null,
      suggestions: automatic[t.key]?.choices ?? [],
      checked: automatic[t.key]?.complete === true,
    })),
  }));
  return { songs, playlists, feedback: all("feedback"), config: config() };
}
function validateOnline(s) {
  if (
    !s ||
    typeof s.id !== "string" ||
    !s.id.startsWith("online:") ||
    typeof s.title !== "string" ||
    typeof s.artist !== "string"
  )
    throw Error("線上曲目格式錯誤");
  const url = new URL(s.url);
  const allowed =
    url.hostname.endsWith(".storage.jamendo.com") ||
    url.hostname === "upload.wikimedia.org" ||
    (url.hostname === "archive.org" && url.pathname.startsWith("/download/"));
  if (
    url.protocol !== "https:" ||
    !allowed ||
    url.port ||
    url.username ||
    url.password
  )
    throw Error("請從線上搜尋結果選擇曲目");
}
function transaction(fn) {
  db.exec("BEGIN");
  try {
    fn();
    db.exec("COMMIT");
  } catch (e) {
    db.exec("ROLLBACK");
    throw e;
  }
}
function appendSong(playlist, body) {
  const online = body.online != null;
  const song = online ? body.online : get("song", body.song);
  if (online) validateOnline(song);
  if (!song) throw Error("找不到歌曲");
  const key = online ? song.id : "nav:" + song.id;
  playlist.tracks.push({ key, title: song.title, artist: song.artist });
  save(online ? "onlineMatch" : "match", key, online ? song : song.id);
  save("playlist", playlist.id, playlist);
}
function upstream(endpoint, params) {
  const { url } = config();
  const { NAVIDROME_USER: u, NAVIDROME_PASSWORD: password } = process.env;
  if (!u || !password || !url) throw Error("請設定 Navidrome 網址及帳密");
  const s = randomBytes(12).toString("hex");
  const t = createHash("md5")
    .update(password + s)
    .digest("hex");
  return (
    url.replace(/\/$/, "") +
    "/rest/" +
    endpoint +
    "?" +
    new URLSearchParams({
      u,
      s,
      t,
      v: "1.16.1",
      c: "Xmusic",
      f: "json",
      ...params,
    })
  );
}
async function refresh() {
  const catalog = new Map();
  for (let offset = 0; ; ) {
    const response = await fetch(
      upstream("search3", {
        query: "",
        songCount: "500",
        albumCount: "0",
        artistCount: "0",
        songOffset: String(offset),
      }),
      { signal: AbortSignal.timeout(30000) },
    );
    if (!response.ok) throw Error("Navidrome HTTP " + response.status);
    const body = (await response.json())["subsonic-response"];
    if (body?.status !== "ok")
      throw Error(body?.error?.message ?? "無法讀取 Navidrome 曲庫");
    const page = body.searchResult3?.song ?? [];
    if (!page.length) break;
    const before = catalog.size;
    for (const { id, title, artist, duration, genre, isrc } of page)
      catalog.set(id, {
        id,
        title,
        artist,
        duration,
        genre,
        isrc: Array.isArray(isrc) ? isrc : isrc ? [isrc] : [],
      });
    if (before === catalog.size) throw Error("Navidrome 回傳重複分頁");
    offset += page.length;
  }
  transaction(() => {
    db.prepare("DELETE FROM objects WHERE kind='song'").run();
    for (const [id, song] of catalog) save("song", id, song);
  });
}
function json(res, status, value) {
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
  });
  res.end(JSON.stringify(value));
}
const digest = (value) => createHash("sha256").update(value).digest();
const authorized = digest("Bearer " + token);
export function listen(port = 8731) {
  return createServer(async (req, res) => {
    const url = new URL(req.url, "http://localhost");
    if (
      req.method === "GET" &&
      ["/oauth/callback/spotify", "/oauth/callback/youtube"].includes(
        url.pathname,
      )
    ) {
      try {
        await accounts.callback(
          url.pathname.split("/").pop(),
          url.searchParams,
        );
        res.writeHead(200, {
          "Content-Type": "text/plain; charset=utf-8",
          "Cache-Control": "no-store",
          "Referrer-Policy": "no-referrer",
        });
        return res.end("已連接來源帳號，請返回 Xmusic 選歌單。");
      } catch (e) {
        return json(res, 400, { error: e.message });
      }
    }
    if (!timingSafeEqual(authorized, digest(req.headers.authorization ?? "")))
      return json(res, 401, { error: "連線金鑰無效" });
    try {
      if (req.method === "GET" && url.pathname === "/state")
        return json(res, 200, state());
      if (req.method === "GET" && url.pathname === "/stream") {
        const id = url.searchParams.get("id");
        if (!id || !get("song", id))
          return json(res, 404, { error: "曲目已移除" });
        const quality =
          url.searchParams.get("quality") === "mobile"
            ? { maxBitRate: String(config().bitrate), format: "mp3" }
            : { format: "raw" };
        const abort = new AbortController();
        res.on("close", () => abort.abort());
        const audio = await fetch(upstream("stream", { id, ...quality }), {
          headers: req.headers.range ? { Range: req.headers.range } : {},
          signal: abort.signal,
        });
        if (
          !audio.ok ||
          /json|xml/.test(audio.headers.get("content-type") ?? "")
        )
          return json(res, 502, { error: "無法取得音源" });
        for (const h of [
          "content-type",
          "content-length",
          "content-range",
          "accept-ranges",
        ])
          if (audio.headers.has(h)) res.setHeader(h, audio.headers.get(h));
        res.writeHead(audio.status);
        await pipeline(Readable.fromWeb(audio.body), res);
        return;
      }
      if (req.method !== "POST") return json(res, 404, { error: "找不到操作" });
      let size = 0;
      const chunks = [];
      for await (const chunk of req) {
        size += chunk.length;
        if (size > 16 * 1024 * 1024)
          return json(res, 413, { error: "匯出檔超過 16 MiB" });
        chunks.push(chunk);
      }
      const b = JSON.parse(Buffer.concat(chunks).toString() || "{}");
      switch (url.pathname) {
        case "/admin/account":
          save(
            "secret",
            "oauth:" + b.provider,
            accounts.settings(b.provider, b.id, b.secret),
          );
          break;
        case "/account/login":
          return json(
            res,
            200,
            accounts.begin(
              b.provider,
              get("secret", "oauth:" + b.provider),
              b.redirect,
            ),
          );
        case "/account/lists":
          return json(
            res,
            200,
            await accounts.playlists(accounts.session(b.ticket)),
          );
        case "/account/close":
          accounts.closeSession(b.ticket);
          break;
        case "/account/import": {
          const list = await accounts.readPlaylist(
            accounts.session(b.ticket),
            b.id,
          );
          save("playlist", list.id, list);
          return json(res, 200, { id: list.id });
        }
        case "/admin": {
          const parsed = new URL(b.url);
          if (
            !["https:", "http:"].includes(parsed.protocol) ||
            parsed.username ||
            parsed.password ||
            parsed.search ||
            parsed.hash ||
            ![64, 96, 128, 192].includes(b.bitrate)
          )
            throw Error("管理設定無效");
          save("admin", "config", { url: parsed.href, bitrate: b.bitrate });
          break;
        }
        case "/refresh":
          await refresh();
          break;
        case "/admin/youtube-key": {
          if (typeof b.key !== "string" || !b.key.trim())
            throw Error("請輸入 API 金鑰");
          save("secret", "youtube", b.key.trim());
          break;
        }
        case "/import/paste": {
          const text = b.content?.trim();
          if (!text) throw Error("請貼入歌曲或公開歌單連結");
          const list = /^https?:\/\/\S+$/i.test(text)
            ? await importYoutube(text, get("secret", "youtube"))
            : pastedPlaylist(b.name, text);
          save("playlist", list.id, list);
          return json(res, 200, { id: list.id, count: list.tracks.length });
        }
        case "/import": {
          const lists = parseExport(b.filename, b.content);
          transaction(() => lists.forEach((p) => save("playlist", p.id, p)));
          return json(res, 200, { ids: lists.map((p) => p.id) });
        }
        case "/match/auto": {
          const list = get("playlist", b.playlist);
          if (
            !list?.tracks.some((t) => t.key === b.key) ||
            !Array.isArray(b.choices) ||
            b.choices.length > 50 ||
            typeof b.complete !== "boolean"
          )
            throw Error("配對資料無效");
          for (const song of b.choices) validateOnline(song);
          if (b.selected && (b.choices.length !== 1 || !b.complete))
            throw Error("錄音版本需要確認");
          if (!get("match", b.key) && !get("onlineMatch", b.key))
            save("automatic", b.key, {
              song: b.selected ? b.choices[0] : null,
              choices: b.selected ? [] : b.choices,
              complete: b.complete,
            });
          break;
        }
        case "/match/online": {
          const s = b.song;
          validateOnline(s);
          if (
            !Object.values(all("playlist")).some((p) =>
              p.tracks.some((t) => t.key === b.key),
            )
          )
            throw Error("找不到曲目");
          save("onlineMatch", b.key, s);
          break;
        }
        case "/match":
          if (
            !get("song", b.song) ||
            !Object.values(all("playlist")).some((p) =>
              p.tracks.some((t) => t.key === b.key),
            )
          )
            throw Error("找不到配對曲目");
          transaction(() => {
            save("match", b.key, b.song);
            db.prepare("DELETE FROM objects WHERE kind=? AND id=?").run(
              "onlineMatch",
              b.key,
            );
          });
          break;
        case "/edit": {
          const p = get("playlist", b.playlist);
          if (!p) throw Error("找不到歌單");
          if (b.action === "append") {
            transaction(() => appendSong(p, b));
          } else if (b.action === "remove") {
            if (p.tracks[b.index]?.key !== b.key || !Number.isInteger(b.index))
              throw Error("歌單有更新，請重新整理");
            p.tracks.splice(b.index, 1);
            save("playlist", p.id, p);
          } else throw Error("未知的歌單操作");
          break;
        }
        case "/create": {
          if (typeof b.name !== "string" || !b.name.trim())
            throw Error("請輸入歌單名稱");
          const id = "private:" + randomBytes(12).toString("hex");
          const playlist = { id, name: b.name.trim(), tracks: [] };
          if (b.song != null || b.online != null)
            transaction(() => appendSong(playlist, b));
          else save("playlist", id, playlist);
          break;
        }
        case "/feedback": {
          if (
            !get("song", b.song) ||
            !["like", "dislike", "skip", "complete", "replay"].includes(b.event)
          )
            throw Error("無效的聆聽回饋");
          const f = get("feedback", b.song) ?? {};
          if (["like", "dislike"].includes(b.event)) {
            f[b.event] = b.value === true;
            if (f[b.event]) f[b.event === "like" ? "dislike" : "like"] = false;
          } else f[b.event] = (f[b.event] ?? 0) + 1;
          save("feedback", b.song, f);
          break;
        }
        case "/radio": {
          const { songs, playlists, feedback } = state();
          return json(
            res,
            200,
            radio(
              b.seed,
              songs,
              playlists.map((p) => p.tracks.map((t) => t.song)),
              feedback,
            ),
          );
        }
        default:
          return json(res, 404, { error: "找不到操作" });
      }
      json(res, 200, { ok: true });
    } catch (e) {
      if (!res.headersSent && !res.destroyed)
        json(res, 400, { error: e.message });
    }
  }).listen(port, "127.0.0.1");
}
if (import.meta.main)
  listen().once("listening", () =>
    console.log("Xmusic listening on http://127.0.0.1:8731"),
  );
