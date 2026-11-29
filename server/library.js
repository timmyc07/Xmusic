import { basename, extname } from "node:path";

const clean = (value) =>
  String(value ?? "")
    .normalize("NFKC")
    .trim()
    .toLowerCase();

function csv(text) {
  const rows = [];
  let row = [],
    field = "",
    quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c === '"' && quoted && text[i + 1] === '"') {
      field += '"';
      i++;
    } else if (c === '"') quoted = !quoted;
    else if (c === "," && !quoted) {
      row.push(field);
      field = "";
    } else if (c === "\n" && !quoted) {
      rows.push([...row, field.replace(/\r$/, "")]);
      row = [];
      field = "";
    } else field += c;
  }
  if (quoted) throw Error("CSV 引號未閉合");
  if (field || row.length) rows.push([...row, field.replace(/\r$/, "")]);
  return rows;
}

export function parseExport(filename, content) {
  const text = content.replace(/^\uFEFF/, "");
  if (/\.json$/i.test(filename)) {
    const { playlists } = JSON.parse(text);
    if (!Array.isArray(playlists)) throw Error("請選擇 Spotify Playlist JSON");
    const seen = new Map();
    return playlists.map((p) => {
      if (!p.name || !Array.isArray(p.items))
        throw Error("Spotify 歌單格式錯誤");
      const occurrence = seen.get(p.name) ?? 0;
      seen.set(p.name, occurrence + 1);
      return {
        id: p.uri ?? JSON.stringify(["spotify", filename, p.name, occurrence]),
        name: p.name,
        tracks: p.items.map(({ track, episode, localTrack }, index) => {
          const t = track ?? episode ?? localTrack ?? {};
          const uri = t.trackUri ?? t.episodeUri;
          return {
            key:
              uri ??
              JSON.stringify([
                "local",
                p.name,
                t.artistName,
                t.trackName,
                index,
              ]),
            title: t.trackName ?? t.episodeName ?? "未知曲目",
            artist: t.artistName ?? t.showName ?? "",
            isrc: t.isrc,
            duration: t.durationMs / 1000 || null,
            url: /^spotify:(track|episode):[a-zA-Z0-9]+$/.test(uri)
              ? "https://open.spotify.com/" + uri.split(":").slice(1).join("/")
              : null,
          };
        }),
      };
    });
  }
  const [header = [], ...rows] = csv(text);
  if (header.includes("Track URI") && header.includes("Track Name")) {
    const name = basename(filename, extname(filename));
    const tracks = rows
      .filter((row) => row.some(Boolean))
      .map((row) => {
        const value = (column) => row[header.indexOf(column)]?.trim();
        const key = value("Track URI"),
          title = value("Track Name");
        if (!key || !title) throw Error("Spotify CSV 缺少曲目識別碼或歌名");
        return {
          key,
          title,
          artist: value("Artist Name(s)") ?? "",
          duration: Number(value("Track Duration (ms)")) / 1000 || null,
          isrc: value("ISRC"),
          url: /^spotify:track:[a-zA-Z0-9]+$/.test(key)
            ? "https://open.spotify.com/track/" + key.split(":")[2]
            : null,
        };
      });
    return [{ id: "exportify:" + name, name, tracks }];
  }
  const idColumn = header.indexOf("Video ID");
  if (idColumn < 0) throw Error("請選擇含 Video ID 的 Takeout CSV 或 Spotify Exportify 歌單 CSV");
  const name = basename(filename, extname(filename)).replace(/-videos$/i, "");
  return [
    {
      id: "youtube:" + name,
      name,
      tracks: rows
        .filter((row) => row.some(Boolean))
        .map((row) => {
          const id = row[idColumn]?.trim();
          if (!/^[\w-]{11}$/.test(id)) throw Error("Takeout Video ID 格式錯誤");
          return {
            key: "youtube:" + id,
            title: row[header.indexOf("Video Title")] || id,
            artist: row[header.indexOf("Artist")] || "",
            url: "https://music.youtube.com/watch?v=" + id,
          };
        }),
    },
  ];
}

export function resolveTrack(track, songs, saved) {
  if (saved && songs.some((s) => s.id === saved))
    return { song: saved, candidates: [] };
  const isrc = clean(track.isrc);
  const exact = isrc
    ? songs.filter((s) => s.isrc?.some((code) => clean(code) === isrc))
    : [];
  const matches = exact.length
    ? exact
    : songs.filter(
        (s) =>
          clean(s.title) === clean(track.title) &&
          (!track.artist || clean(s.artist) === clean(track.artist)),
      );
  const selected = matches.filter(
    (s) =>
      !track.duration ||
      !s.duration ||
      Math.abs(s.duration - track.duration) <= 3,
  );
  if (selected.length === 1 && (exact.length || track.artist))
    return { song: selected[0].id, candidates: [] };
  return { song: null, candidates: matches.map((s) => s.id) };
}

export function radio(seed, songs, playlists, feedback) {
  const byId = new Map(songs.map((s) => [s.id, s]));
  const start = byId.get(seed);
  if (!start) return [];
  const together = new Map();
  for (const ids of playlists)
    if (ids.includes(seed)) {
      for (const id of new Set(ids))
        together.set(id, (together.get(id) ?? 0) + 1);
    }
  const ranked = songs
    .filter((s) => s.id !== seed && !feedback[s.id]?.dislike)
    .map((song) => {
      const f = feedback[song.id] ?? {};
      const score =
        (together.get(song.id) ?? 0) * 4 +
        (song.artist === start.artist ? 3 : 0) +
        (song.genre && song.genre === start.genre ? 2 : 0) +
        (f.like ? 4 : 0) +
        Math.min(f.complete ?? 0, 4) +
        Math.min(f.replay ?? 0, 3) -
        Math.min(f.skip ?? 0, 5);
      return { song, score };
    })
    .sort((a, b) => b.score - a.score || a.song.id.localeCompare(b.song.id));
  const result = [];
  let previous = start.artist;
  while (ranked.length && result.length < 10) {
    const i = ranked.findIndex((r) => r.song.artist !== previous);
    const [{ song }] = ranked.splice(Math.max(i, 0), 1);
    previous = song.artist;
    result.push(song.id);
  }
  return result;
}
