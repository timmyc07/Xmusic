import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { once } from "node:events";
import { spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

test("two clients share imported playlists, manual matches and feedback; stream forwards ranges", async (t) => {
  const dir = await mkdtemp(join(tmpdir(), "xmusic-test-"));
  const nav = createServer((req, res) => {
    const url = new URL(req.url, "http://local");
    if (url.pathname === "/rest/stream") {
      assert.equal(req.headers.range, "bytes=0-1");
      assert.equal(url.searchParams.get("format"), "raw");
      res.writeHead(206, {
        "content-type": "audio/mpeg",
        "content-range": "bytes 0-1/4",
      });
      res.end("ab");
    } else {
      const song =
        url.searchParams.get("songOffset") === "0"
          ? [{ id: "one", artist: "A", title: "Song" }]
          : [];
      res.end(
        JSON.stringify({
          "subsonic-response": { status: "ok", searchResult3: { song } },
        }),
      );
    }
  }).listen(0, "127.0.0.1");
  await once(nav, "listening");
  const script =
    "import {listen} from " +
    JSON.stringify(new URL("./main.js", import.meta.url).href) +
    ';const s=listen(0);s.once("listening",()=>console.log(s.address().port));';
  const child = spawn(process.execPath, ["--input-type=module", "-e", script], {
    cwd: dir,
    env: {
      ...process.env,
      XMUSIC_TOKEN: "fixture-token",
      NAVIDROME_PASSWORD: "fixture-pass",
      NAVIDROME_USER: "fixture-user",
    },
    stdio: ["ignore", "pipe", "inherit"],
  });
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) {
      const done = once(child, "exit");
      child.kill();
      await done;
    }
    nav.closeAllConnections();
    await new Promise((resolve) => nav.close(resolve));
    await rm(dir, { recursive: true, force: true });
  });
  const port = await Promise.race([
    once(child.stdout, "data").then(([d]) => String(d).trim()),
    once(child, "exit").then(() => {
      throw Error("test server could not start");
    }),
  ]);
  const base = "http://127.0.0.1:" + port;
  const headers = { Authorization: "Bearer fixture-token" };
  async function post(path, data) {
    const response = await fetch(base + path, {
      method: "POST",
      headers,
      body: JSON.stringify(data),
    });
    assert.equal(response.status, 200, await response.text());
  }
  assert.equal((await fetch(base + "/state")).status, 401);
  await post("/admin", {
    url: "http://127.0.0.1:" + nav.address().port,
    bitrate: 128,
  });
  await post("/refresh", {});
  const file = {
    filename: "Liked-videos.csv",
    content: "Video ID,Time Added\nabcdefghijk,2026\nabcdefghijk,2026",
  };
  await post("/import", file);
  await post("/match", { key: "youtube:abcdefghijk", song: "one" });
  await post("/feedback", { song: "one", event: "like", value: true });
  await post("/import", file);
  const state = await (await fetch(base + "/state", { headers })).json();
  assert.equal(state.playlists.length, 1);
  assert.deepEqual(
    state.playlists[0].tracks.map((t) => t.song),
    ["one", "one"],
  );
  assert.equal(state.feedback.one.like, true);
  const paste = { name: "Road", content: "A - First\nB - Second\nA - First" };
  await post("/import/paste", paste);
  const key = JSON.stringify(["text", "A", "First"]);
  const song = {
    id: "online:commons:42",
    title: "First",
    artist: "A",
    url: "https://upload.wikimedia.org/example.mp3",
  };
  const batch = {
    playlist: "text:Road",
    key,
    choices: [song],
    complete: true,
    selected: false,
  };
  await post("/match/auto", batch);
  const current = async () =>
    (await (await fetch(base + "/state", { headers })).json()).playlists.find(
      (p) => p.name === "Road",
    ).tracks[0];
  assert.equal((await current()).suggestions[0].id, song.id);
  await post("/match/auto", { ...batch, selected: true });
  assert.equal((await current()).online.id, song.id);
  await post("/match/online", { key, song });
  await post("/match/auto", { ...batch, choices: [] });
  await post("/import/paste", paste);
  const synced = await (await fetch(base + "/state", { headers })).json();
  const road = synced.playlists.find((p) => p.name === "Road");
  assert.deepEqual(
    road.tracks.map((t) => t.online?.id),
    [song.id, undefined, song.id],
  );
  const stream = await fetch(base + "/stream?id=one", {
    headers: { ...headers, Range: "bytes=0-1" },
  });
  assert.equal(stream.status, 206);
  assert.equal(await stream.text(), "ab");
  await post("/create", { name: "Discoveries", online: song });
  const saved = async () =>
    (await (await fetch(base + "/state", { headers })).json()).playlists.find(
      (p) => p.name === "Discoveries",
    );
  const created = await saved();
  assert.deepEqual(created.tracks[0].online, song);
  await post("/edit", { playlist: created.id, action: "append", song: "one" });
  assert.equal((await saved()).tracks[1].song, "one");
  await post("/edit", { playlist: created.id, action: "append", online: song });
  assert.equal((await saved()).tracks[2].online.url, song.url);
});
