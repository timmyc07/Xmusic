import { test } from "node:test";
import assert from "node:assert/strict";
import {
  begin,
  callback,
  session,
  playlists,
  readPlaylist,
  closeSession,
} from "./accounts.js";
import { createHash } from "node:crypto";

test("PKCE login is single-use and lists only the signed-in Spotify user's importable playlists", async () => {
  const start = begin(
    "spotify",
    { id: "app" },
    "http://127.0.0.1:8731/oauth/callback/spotify",
  );
  const params = new URL(start.url).searchParams;
  const code = new URLSearchParams({
    state: params.get("state"),
    code: "test",
  });
  assert.deepEqual(await playlists(session(start.ticket)), { pending: true });
  await assert.rejects(callback("youtube", code));
  await callback("spotify", code, async (url, { body }) => {
    assert.equal(
      params.get("code_challenge"),
      createHash("sha256")
        .update(body.get("code_verifier"))
        .digest("base64url"),
    );
    return Response.json({ access_token: "test-access" });
  });
  await assert.rejects(callback("spotify", code));
  const s = session(start.ticket);
  async function mock(url, { headers }) {
    assert.equal(headers.Authorization, "Bearer test-access");
    if (url.pathname.endsWith("/me")) return Response.json({ id: "user" });
    if (url.pathname.endsWith("/me/playlists"))
      return Response.json({
        items: [
          { id: "mine", name: "Trip", owner: { id: "user" } },
          { id: "other", owner: { id: "other" } },
        ],
      });
    const song = {
      item: { uri: "spotify:track:1", name: "First", artists: [{ name: "A" }] },
    };
    return Response.json({
      items: [song],
      next: url.searchParams.get("offset") === "0" ? "next" : null,
    });
  }
  assert.deepEqual(
    (await playlists(s, mock)).lists.map((p) => p.id),
    ["liked", "mine"],
  );
  assert.deepEqual(
    (await readPlaylist(s, "mine", mock)).tracks.map((t) => t.key),
    ["spotify:track:1", "spotify:track:1"],
  );
  await assert.rejects(readPlaylist(s, "other", mock));
  closeSession(start.ticket);
  assert.throws(() => session(start.ticket));
});

test("YouTube retrieves account playlists and authorized likes and preserves metadata", async () => {
  const s = { provider: "youtube", access: "x" };
  const fetchPage = async (url) =>
    Response.json(
      url.pathname.endsWith("/channels")
        ? {
            items: [{ contentDetails: { relatedPlaylists: { likes: "LL1" } } }],
          }
        : url.pathname.endsWith("/playlists")
          ? { items: [{ id: "PL1", snippet: { title: "My list" } }] }
          : {
              items: [
                {
                  snippet: {
                    resourceId: { videoId: "video" },
                    title: "Band - Song (Official Music Video)",
                    videoOwnerChannelTitle: "Band - Topic",
                  },
                },
              ],
            },
    );
  assert.deepEqual(
    (await playlists(s, fetchPage)).lists.map((p) => p.id),
    ["LL1", "PL1"],
  );
  assert.equal(
    (await readPlaylist(s, "PL1", fetchPage)).tracks[0].title,
    "Song",
  );
  assert.equal(
    (await readPlaylist(s, "PL1", fetchPage)).tracks[0].artist,
    "Band",
  );
});
