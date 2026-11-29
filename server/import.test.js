import { test } from "node:test";
import assert from "node:assert/strict";
import { pastedPlaylist, importYoutube, youtubePlaylistId } from "./import.js";

test("pasted lists preserve order, duplicates and stable recording keys", () => {
  const list = pastedPlaylist(
    " Trip ",
    "Singer - First\r\nSecond\n\nSinger - First",
  );
  assert.equal(list.name, "Trip");
  assert.deepEqual(
    list.tracks.map((t) => t.title),
    ["First", "Second", "First"],
  );
  assert.equal(list.tracks[0].key, list.tracks[2].key);
  assert.equal(list.id, pastedPlaylist("Trip", "Updated").id);
});

test("YouTube import follows every page before returning the ordered playlist", async () => {
  const link = "https://music.youtube.com/playlist?list=PL123";
  const requests = [];
  const result = await importYoutube(link, "test-key", async (url, options) => {
    assert.equal(options.headers["X-Goog-Api-Key"], "test-key");
    requests.push(url);
    const item = (title) => ({
      snippet: { title, resourceId: { videoId: title } },
    });
    if (url.pathname.endsWith("/playlists"))
      return Response.json({ items: [{ snippet: { title: "Trip" } }] });
    return Response.json(
      url.searchParams.has("pageToken")
        ? { items: [item("second"), item("first")] }
        : { items: [item("first")], nextPageToken: "next" },
    );
  });
  assert.equal(requests[2].searchParams.get("pageToken"), "next");
  assert.deepEqual(
    result.tracks.map((t) => t.key),
    ["youtube:first", "youtube:second", "youtube:first"],
  );
  assert.throws(
    () => youtubePlaylistId("https://music.youtube.com/playlist?list=LM"),
    /Takeout/,
  );
  await assert.rejects(importYoutube(link, null), /金鑰/);
});
