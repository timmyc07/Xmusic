import test from "node:test";
import assert from "node:assert/strict";
import { parseExport, resolveTrack, radio } from "./library.js";

test("Takeout retains order, duplicate videos and original link without invented metadata", () => {
  const [p] = parseExport(
    "Liked Music-videos.csv",
    "\uFEFFVideo ID,Time Added\r\nabcdefghijk,2025\r\nabcdefghijk,2026\r\n",
  );
  assert.equal(p.name, "Liked Music");
  assert.equal(p.tracks.length, 2);
  assert.equal(p.tracks[0].key, p.tracks[1].key);
  assert.equal(
    p.tracks[0].url,
    "https://music.youtube.com/watch?v=abcdefghijk",
  );
  assert.throws(
    () => parseExport("x.csv", "Playlist ID,Title\na,b"),
    /Video ID/,
  );
});
test("Spotify retains tracks, episodes and duplicate playlist names", () => {
  const item = {
    track: {
      trackUri: "spotify:track:abc",
      trackName: "Night",
      artistName: "A",
    },
  };
  const p = {
    name: "Faves",
    items: [
      item,
      item,
      { episode: { episodeUri: "spotify:episode:xyz", episodeName: "Hi" } },
    ],
  };
  const inputs = parseExport(
    "Playlist1.json",
    JSON.stringify({ playlists: [p, p] }),
  );
  assert.notEqual(inputs[0].id, inputs[1].id);
  assert.equal(inputs[0].tracks[2].url, "https://open.spotify.com/episode/xyz");
  assert.deepEqual(inputs[0].tracks[0], inputs[0].tracks[1]);
});
const songs = [
  {
    id: "a",
    title: "Night",
    artist: "One",
    duration: 100,
    genre: "jazz",
    isrc: ["CODE"],
  },
  { id: "b", title: "Night", artist: "One", duration: 200, genre: "jazz" },
  { id: "c", title: "Night (Live)", artist: "One", duration: 100 },
  { id: "d", title: "Dawn", artist: "Two", duration: 100, genre: "jazz" },
];
test("matching distinguishes versions, flags ambiguity, retains manual picks", () => {
  const t = { title: "Night", artist: "One" };
  assert.deepEqual(resolveTrack(t, songs).candidates, ["a", "b"]);
  assert.equal(resolveTrack({ ...t, duration: 201 }, songs).song, "b");
  assert.equal(
    resolveTrack({ ...t, title: "夜", isrc: "code" }, songs).song,
    "a",
  );
  assert.equal(resolveTrack(t, songs, "c").song, "c");
  assert.equal(resolveTrack({ title: "Night (Live)" }, songs).song, null);
});
test("radio excludes seed, dislikes and repeated recordings and varies artists", () => {
  assert.deepEqual(radio("a", songs, [["a", "b"]], { c: { dislike: true } }), [
    "d",
    "b",
  ]);
});

test("Exportify CSV imports quoted titles, recording IDs and duplicates", () => {
  const row = 'spotify:track:abc,"Part I, Live",Band,120000,TESTISRC';
  const csv = [
    "Track URI,Track Name,Artist Name(s),Track Duration (ms),ISRC",
    row,
    row,
  ].join("\n");
  const [list] = parseExport("Road.csv", csv);
  assert.equal(list.name, "Road");
  assert.equal(list.tracks.length, 2);
  assert.deepEqual(list.tracks[0], {
    key: "spotify:track:abc",
    title: "Part I, Live",
    artist: "Band",
    duration: 120,
    isrc: "TESTISRC",
    url: "https://open.spotify.com/track/abc",
  });
});
