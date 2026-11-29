export function pastedPlaylist(name, text) {
  if (typeof name !== "string" || !name.trim() || typeof text !== "string")
    throw Error("請填寫歌單名稱與歌曲清單");
  const lines = text
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);
  if (!lines.length) throw Error("請至少貼上一首歌曲");
  const tracks = lines.map((line) => {
    if (/^https?:\/\//i.test(line))
      throw Error(
        "文字模式請貼歌名或「歌手 - 歌名」；YouTube 公開歌單請單獨貼上連結",
      );
    const parts = line.split(/\s+[-–—]\s+/);
    const artist = parts.length > 1 ? parts.shift().trim() : "";
    const title = parts.join(" - ").trim();
    return { key: JSON.stringify(["text", artist, title]), artist, title };
  });
  return { id: "text:" + name.trim(), name: name.trim(), tracks };
}

export function youtubePlaylistId(text) {
  const url = new URL(text);
  const id = url.searchParams.get("list");
  if (
    url.protocol !== "https:" ||
    ![
      "www.youtube.com",
      "youtube.com",
      "music.youtube.com",
      "m.youtube.com",
    ].includes(url.hostname) ||
    url.pathname !== "/playlist" ||
    !id ||
    !/^[\w-]+$/.test(id)
  )
    throw Error("請貼上完整的 YouTube 或 YouTube Music 歌單網址");
  if (["LM", "LL", "WL"].includes(id))
    throw Error("私人收藏請使用 Takeout 檔案或貼上曲目清單");
  return id;
}

export async function importYoutube(text, key, request = fetch) {
  const id = youtubePlaylistId(text);
  if (!key)
    throw Error("請先在管理頁設定 YouTube Data API 金鑰，或直接貼上歌曲清單");
  async function page(endpoint, params) {
    const url = new URL("https://www.googleapis.com/youtube/v3/" + endpoint);
    url.search = new URLSearchParams(params).toString();
    const response = await request(url, {
      headers: { "X-Goog-Api-Key": key },
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok)
      throw Error(
        "YouTube 無法讀取歌單（HTTP " +
          response.status +
          "），請確認公開狀態與 API 配額",
      );
    return response.json();
  }
  const header = await page("playlists", { part: "snippet", id });
  if (!header.items?.length) throw Error("找不到可讀取的公開歌單");
  const tracks = [];
  let token;
  do {
    const data = await page("playlistItems", {
      part: "snippet",
      playlistId: id,
      maxResults: "50",
      ...(token ? { pageToken: token } : {}),
    });
    for (const { snippet: s } of data.items) {
      const video = s.resourceId.videoId;
      tracks.push({
        key: "youtube:" + video,
        title: s.title,
        artist: s.videoOwnerChannelTitle ?? "",
        url: "https://music.youtube.com/watch?v=" + video,
      });
    }
    token = data.nextPageToken;
  } while (token);
  return {
    id: "youtube-list:" + id,
    name: header.items[0].snippet.title,
    tracks,
  };
}
