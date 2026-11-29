import { createHash, randomBytes } from "node:crypto";

const providers = {
  spotify: {
    auth: "https://accounts.spotify.com/authorize",
    token: "https://accounts.spotify.com/api/token",
    scope:
      "playlist-read-private playlist-read-collaborative user-library-read",
  },
  youtube: {
    auth: "https://accounts.google.com/o/oauth2/v2/auth",
    token: "https://oauth2.googleapis.com/token",
    scope: "https://www.googleapis.com/auth/youtube.readonly",
  },
};
const sessions = new Map();
const nonce = () => randomBytes(32).toString("base64url");
export function settings(provider, id, secret) {
  if (
    !Object.hasOwn(providers, provider) ||
    typeof id !== "string" ||
    !id.trim() ||
    (provider === "youtube" && (typeof secret !== "string" || !secret.trim()))
  )
    throw Error("請填寫來源的 OAuth 應用程式資料");
  return {
    id: id.trim(),
    secret: provider === "youtube" ? secret.trim() : null,
  };
}
export function begin(provider, config, redirect) {
  if (!Object.hasOwn(providers, provider) || !config)
    throw Error("請先在管理頁設定此來源的 OAuth 應用程式");
  const uri = new URL(redirect);
  if (
    !(
      uri.protocol === "https:" ||
      (uri.protocol === "http:" && uri.hostname === "127.0.0.1")
    ) ||
    !uri.pathname.endsWith("/oauth/callback/" + provider) ||
    uri.username ||
    uri.password ||
    uri.search ||
    uri.hash
  )
    throw Error("回呼網址需使用 HTTPS 或 127.0.0.1");
  const ticket = nonce(),
    state = nonce(),
    verifier = nonce();
  const entry = {
    provider,
    config,
    redirect,
    state,
    verifier,
    expires: Date.now() + 15 * 60000,
  };
  sessions.set(ticket, entry);
  const timer = setTimeout(() => sessions.delete(ticket), 15 * 60000);
  timer.unref();
  const url = new URL(providers[provider].auth);
  url.search = new URLSearchParams({
    client_id: config.id,
    redirect_uri: redirect,
    response_type: "code",
    scope: providers[provider].scope,
    state,
    code_challenge_method: "S256",
    code_challenge: createHash("sha256").update(verifier).digest("base64url"),
  });
  return { ticket, url: url.href };
}
export async function callback(provider, params, request = fetch) {
  const state = params.get("state");
  const s =
    state &&
    [...sessions.values()].find(
      (s) =>
        s.state === state && s.provider === provider && s.expires > Date.now(),
    );
  if (!s) throw Error("登入請求已過期或已使用");
  delete s.state;
  try {
    if (!params.get("code") || params.has("error"))
      throw Error("來源帳號未授權");
    const body = new URLSearchParams({
      grant_type: "authorization_code",
      client_id: s.config.id,
      redirect_uri: s.redirect,
      code_verifier: s.verifier,
      code: params.get("code"),
    });
    if (s.config.secret) body.set("client_secret", s.config.secret);
    const res = await request(providers[provider].token, {
      method: "POST",
      body,
      signal: AbortSignal.timeout(15000),
    });
    if (!res.ok)
      throw Error("授權碼交換失敗，請確認 Client ID、Secret 與回呼網址");
    const data = await res.json();
    if (!data.access_token) throw Error("來源未提供授權");
    s.access = data.access_token;
  } catch (e) {
    s.error = e.message;
    throw e;
  }
}
export function session(ticket) {
  const s = sessions.get(ticket);
  if (!s || s.expires < Date.now()) throw Error("登入已過期，請重新連接來源");
  if (s.error) throw Error(s.error);
  return s;
}
export function closeSession(ticket) {
  sessions.delete(ticket);
}
async function page(s, path, params, request) {
  const url = new URL(
    path,
    s.provider === "spotify"
      ? "https://api.spotify.com/v1/"
      : "https://www.googleapis.com/youtube/v3/",
  );
  url.search = new URLSearchParams(params);
  const response = await request(url, {
    headers: { Authorization: "Bearer " + s.access },
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok)
    throw Error(
      "讀取來源失敗（HTTP " + response.status + "），請確認歌單權限或稍後重試",
    );
  return response.json();
}
async function pages(s, path, params, request) {
  const items = [];
  let token;
  do {
    const query =
      s.provider === "spotify"
        ? { limit: 50, offset: items.length }
        : { maxResults: 50, ...(token ? { pageToken: token } : {}) };
    const data = await page(s, path, { ...query, ...params }, request);
    items.push(...data.items);
    token = s.provider === "spotify" ? data.next : data.nextPageToken;
    if (token && !data.items.length) throw Error("來源回傳空白分頁");
  } while (token);
  return items;
}
export async function playlists(s, request = fetch) {
  if (!s.access) return { pending: true };
  if (!s.lists) {
    let lists;
    if (s.provider === "spotify") {
      const me = await page(s, "me", {}, request);
      s.userId = me.id;
      lists = (await pages(s, "me/playlists", {}, request))
        .filter((p) => p && (p.owner?.id === me.id || p.collaborative))
        .map((p) => ({ id: p.id, name: p.name }));
      lists.unshift({ id: "liked", name: "喜歡的歌曲" });
    } else {
      lists = (
        await pages(s, "playlists", { mine: true, part: "snippet" }, request)
      ).map((p) => ({ id: p.id, name: p.snippet.title }));
      const channel = await page(
        s,
        "channels",
        { mine: true, part: "contentDetails" },
        request,
      );
      const id = channel.items[0]?.contentDetails?.relatedPlaylists?.likes;
      if (id && !lists.some((p) => p.id === id))
        lists.unshift({ id, name: "喜歡的影片" });
    }
    s.lists = lists;
  }
  return { lists: s.lists };
}
export async function readPlaylist(s, id, request = fetch) {
  const list = s.lists?.find((p) => p.id === id);
  if (!list) throw Error("請從已登入帳號的歌單中選擇");
  if (s.provider === "youtube") {
    const rows = await pages(
      s,
      "playlistItems",
      { part: "snippet", playlistId: id },
      request,
    );
    return {
      id: "youtube-list:" + id,
      name: list.name,
      tracks: rows.map(({ snippet: v }) => {
        const video = v.resourceId.videoId;
        const channel = (v.videoOwnerChannelTitle ?? "").replace(
          / - Topic$/,
          "",
        );
        const caption = v.title
          .replace(
            /\s*[([](?:official (?:music )?(?:video|audio)|官方(?:音樂)?影片)[)\]]\s*$/i,
            "",
          )
          .trim();
        const parts = /^(.+?)\s+[-–—]\s+(.+)$/.exec(caption);
        const hasArtist =
          parts &&
          parts[1].trim().toLowerCase() ===
            channel.replace(/VEVO$/i, "").trim().toLowerCase();
        return {
          key: "youtube:" + video,
          title: hasArtist ? parts[2] : caption,
          artist: hasArtist ? parts[1] : channel,
          url: "https://music.youtube.com/watch?v=" + video,
        };
      }),
    };
  }
  const liked = id === "liked";
  const rows = await pages(
    s,
    liked ? "me/tracks" : "playlists/" + encodeURIComponent(id) + "/items",
    {},
    request,
  );
  const playlistId = liked
    ? "spotify-liked:" + s.userId
    : "spotify:playlist:" + id;
  return {
    id: playlistId,
    name: list.name,
    tracks: rows.map((r, index) => {
      const song = (liked ? r.track : r.item) ?? {};
      return {
        key: song.uri ?? JSON.stringify([playlistId, index]),
        title: song.name ?? "無法取得曲目資料",
        artist: song.artists?.map((a) => a.name).join(", ") ?? "",
        duration: song.duration_ms / 1000 || null,
        isrc: song.external_ids?.isrc,
        url: song.external_urls?.spotify,
      };
    }),
  };
}
