#!/usr/bin/env node
// A pretend Apple TV for working on the browser controller without building the TV app.
// Serves RuckusCore's controller.html and speaks the same protocol as HostSession
// (hello/welcome, lobbyState, layouts, 10x/s pings with clock sync) over a WebSocket.
//
//   node tools/web/mock-host.mjs            # then open http://<this Mac's IP>:8080 on a phone
//   PORT=9000 node tools/web/mock-host.mjs
//
// The phone gets a menu of every layout kind; pick one to try it. Inputs are logged here,
// with the buzz latency the TV would measure. No dependencies: Node 18+ only.
import { createServer } from "node:http";
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { networkInterfaces } from "node:os";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const pagePath = join(here, "../../RuckusCore/Sources/RuckusCore/Web/controller.html");
const PORT = Number(process.env.PORT || 8080);
const ROOM = process.env.ROOM || "Ruckus Room on Mock TV";
const APP_LINK = "https://testflight.apple.com/join/T5Qrwqd1";
const hostNow = () => performance.now() / 1000;

function page() {
  // Same as WebController.render: JSON with "/" escaped, in place of the marker.
  const json = JSON.stringify({ roomName: ROOM, appLink: APP_LINK, protocolVersion: 1 }).replace(/\//g, "\\/");
  return readFileSync(pagePath, "utf8").replace("/*RUCKUS_CONFIG*/null", json);
}

// ---------- Minimal WebSocket (RFC 6455) ----------
function frame(text) {
  const payload = Buffer.from(text);
  const n = payload.length;
  const head = n < 126 ? Buffer.from([0x81, n]) : n < 65536 ? Buffer.from([0x81, 126, n >> 8, n & 255]) : (() => {
    const b = Buffer.alloc(10); b[0] = 0x81; b[1] = 127; b.writeBigUInt64BE(BigInt(n), 2); return b;
  })();
  return Buffer.concat([head, payload]);
}
function parser(onText, onClose) {
  let buf = Buffer.alloc(0);
  return (chunk) => {
    buf = Buffer.concat([buf, chunk]);
    while (buf.length >= 2) {
      const op = buf[0] & 15, masked = buf[1] & 128;
      let len = buf[1] & 127, off = 2;
      if (len === 126) { if (buf.length < 4) return; len = buf.readUInt16BE(2); off = 4; }
      else if (len === 127) { if (buf.length < 10) return; len = Number(buf.readBigUInt64BE(2)); off = 10; }
      const mask = masked ? buf.subarray(off, off + 4) : null; if (masked) off += 4;
      if (buf.length < off + len) return;
      const data = Buffer.from(buf.subarray(off, off + len));
      if (mask) for (let i = 0; i < data.length; i++) data[i] ^= mask[i % 4];
      buf = buf.subarray(off + len);
      if (op === 1) onText(data.toString());
      else if (op === 8) onClose();
    }
  };
}

// ---------- Room ----------
const players = []; // { id, name, color, score, isVIP, isConnected, isReady, lastGameScore, totalScore }
const conns = new Map(); // playerID -> { sock, clock: [{rtt, offset}], lastRTT }
const tokens = new Map();
let seq = 0, pingID = 0;

function send(pid, type, payload) {
  const c = conns.get(pid); if (!c) return;
  c.sock.write(frame(JSON.stringify({ v: 1, type, seq: ++seq, t: hostNow(), payload })));
}
const lobby = () => players.forEach((p) => p.isConnected && send(p.id, "lobbyState", { players }));
const show = (pid, layout) => send(pid, "layout", Object.assign({ id: randomUUID() }, layout));
function offset(pid) {
  const c = conns.get(pid); if (!c || !c.clock.length) return null;
  return c.clock.reduce((a, b) => (b.rtt < a.rtt ? b : a)).offset;
}

const menu = {
  kind: "buttons", prompt: "Try a controller screen",
  options: ["buttons", "triviaGrid", "echoPads", "pieces", "roll", "bigButton", "potato", "textInput", "kidGuess", "drawCanvas", "vote", "secretCard", "waiting", "tilt", "scoreboard"]
    .map((k, i) => ({ id: "demo-" + k, label: k })),
};
const demos = {
  buttons: { kind: "buttons", prompt: "What's the capital of Australia?", options: [
    { id: "a", label: "Sydney" }, { id: "b", label: "Canberra" }, { id: "c", label: "Melbourne" }, { id: "d", label: "Perth" }] },
  // Shaped like the TV: trivia's lettered 2 × 2 grid, Echo's pads, Pachisi's pieces and die.
  triviaGrid: { kind: "buttons", prompt: "What's the capital of Australia?", columns: 2, options: [
    { id: "a", label: "Sydney", color: "pink", badge: "A" }, { id: "b", label: "Canberra", color: "blue", badge: "B" },
    { id: "c", label: "Melbourne", color: "purple", badge: "C" }, { id: "d", label: "Perth", color: "orange", badge: "D" }] },
  echoPads: { kind: "buttons", prompt: "Tap the 4 colors in order", columns: 2, style: "pads", options: [
    { id: "pad-0", label: "Red", color: "red" }, { id: "pad-1", label: "Blue", color: "blue" },
    { id: "pad-2", label: "Green", color: "green" }, { id: "pad-3", label: "Yellow", color: "yellow" }] },
  pieces: { kind: "buttons", prompt: "You rolled 6! Which piece?", options: [
    { id: "piece-0", label: "Piece 1: bump Bo!", color: "red", badge: "1", badgeStyle: "piece" },
    { id: "piece-2", label: "Piece 3: come out", color: "red", badge: "3", badgeStyle: "piece" }] },
  roll: (p) => ({ kind: "bigButton", label: "Roll!", color: p.color, shape: "die", pressID: "shake", shakeToTap: true, heldLabel: "Let go!" }),
  bigButton: (p) => ({ kind: "bigButton", label: "Buzz!", color: p.color }),
  // Tap PASS and it blows up on you (explosion haptic pattern: long vibration, flash, quake).
  potato: (p) => ({ kind: "bigButton", label: "🥔 PASS!", color: p.color }),
  textInput: { kind: "textInput", prompt: "Guess the drawing! (type menu to go back)", placeholder: "Your guess", maxLength: 30, hint: "_ _ _ _ _" },
  kidGuess: { kind: "textInput", prompt: "What is Ada drawing? Tap it or type it.", placeholder: "Spell it how it sounds", maxLength: 30, hint: "C _ _",
    choices: [{ id: "pick-0", label: "Dog", color: "blue" }, { id: "pick-1", label: "Cat", color: "green" }, { id: "pick-2", label: "Fish", color: "orange" }, { id: "pick-3", label: "Bird", color: "purple" }] },
  drawCanvas: { kind: "drawCanvas", prompt: "Draw: a pineapple", palette: ["#1C1C1E", "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#007AFF", "#AF52DE", "#8E5A2B", "#FFFFFF"],
    actions: [{ id: "undo", label: "Undo" }, { id: "clear", label: "Clear" }, { id: "done", label: "Done", color: "green" }] },
  vote: { kind: "vote", prompt: "Who'd survive longest on a desert island?", options: [{ id: "p1", label: "Grandpa", color: "orange" }, { id: "p2", label: "Aunt Jo", color: "teal" }] },
  secretCard: { kind: "secretCard", title: "You're the detective", body: "The butler was in the garden at 9 pm." },
  waiting: { kind: "waiting", message: "Look at the TV! Back to the menu in 3 s." },
  tilt: { kind: "tilt", prompt: "Roll your marble", hz: 20 },
  // Like the leader's picker on the TV: games grouped like the TV's rows (one too big for the
  // room, faded), then the room buttons, then the scores (should scroll on a phone).
  scoreboard: { kind: "buttons", prompt: "You're the leader. Pick a game:", showsScoreboard: true, options: [
    ...[["Trivia & Words", "Trivia"], ["Trivia & Words", "Buzzer Trivia"], ["Draw & Act", "Draw & Guess"], ["Quick Minigames", "Tap Frenzy"],
      ["Quick Minigames", "Echo"], ["Quick Minigames", "Hot Potato (2–12 players)", true], ["Board, Dice & Cards", "Pachisi"]]
      .map(([section, label, dimmed]) => ({ id: "game-" + label.toLowerCase().replace(/\W+/g, "-"), label, color: "green", section, dimmed })),
    { id: "cycleCrowd", label: "Crowd: Family", color: "purple", section: "Room" },
    { id: "toggleMusic", label: "Music: on", section: "Room" }] },
};
const KID_PICKS = demos.kidGuess.choices.slice();
// The Buzz! demo shows the ❚❚ pause chip in the top bar (canPause: any player can pause a running game).
const plainBuzz = demos.bigButton;
demos.bigButton = (p) => Object.assign(plainBuzz(p), { canPause: true });
const toMenu = (pid, ms = 1200) => setTimeout(() => show(pid, menu), ms);

function onInput(pid, env) {
  const v = env.payload.value, p = players.find((x) => x.id === pid);
  const off = offset(pid), pressed = off == null ? null : env.t - off;
  const latency = pressed == null ? "?" : Math.round((hostNow() - pressed) * 1000) + " ms";
  if (v.kind === "button" && v.id === "room.pause") {
    console.log(`[pause] ${p.name} paused`);
    return show(pid, { kind: "buttons", prompt: "You paused the game.\nTap Resume when everyone's ready.", options: [{ id: "resume", label: "Resume", color: "green" }] });
  }
  if (v.kind === "button" && v.id === "resume") return show(pid, demos.bigButton(p));
  if (v.kind !== "strokes") console.log(`[input] ${p.name}: ${JSON.stringify(v)}  (touch → TV ${latency})`);
  if (v.kind === "button" && v.id.startsWith("demo-")) {
    const name = v.id.slice(5);
    if (name === "scoreboard") { players.forEach((x, i) => { x.lastGameScore = 300 - i * 100; x.totalScore = 900 - i * 200; x.score = 0; }); lobby(); }
    if (name === "kidGuess") demos.kidGuess.choices = KID_PICKS.slice();
    p.lastDemo = name;
    const d = demos[name]; show(pid, typeof d === "function" ? d(p) : d);
    if (name === "waiting" || name === "secretCard") toMenu(pid, name === "waiting" ? 3000 : 8000);
    return;
  }
  switch (v.kind) {
    case "tap":
      if (p.lastDemo === "potato") { send(pid, "haptic", { style: "fail", pattern: "explosion" }); toMenu(pid, 2500); break; }
      send(pid, "haptic", { style: "success" }); p.score += 100; lobby(); toMenu(pid, 1500); break;
    case "button":
      if (v.id === "undo" || v.id === "clear" || v.id === "shake") return; // shake: hold-to-roll began, the tap follows
      if (v.id === "done" || v.id === "playAgain" || v.id === "toggleMusic" || v.id.startsWith("game-")) return toMenu(pid, 200);
      send(pid, "haptic", { style: v.id === "b" ? "success" : "fail" });
      if (v.id === "b") { p.score += 250; lobby(); }
      toMenu(pid);
      break;
    case "vote": send(pid, "haptic", { style: "medium" }); toMenu(pid); break;
    case "text":
      if (v.text.toLowerCase() === "menu") return toMenu(pid, 0);
      if (env.payload.layoutID && demos.kidGuess.choices.some((o) => o.label === v.text)) {
        if (v.text === "Cat") { send(pid, "haptic", { style: "success" }); return toMenu(pid); }
        demos.kidGuess.choices = demos.kidGuess.choices.filter((o) => o.label !== v.text);
        // Like the TV: a wrong tap locks the buttons for 5 s, then live buttons come back.
        show(pid, Object.assign({}, demos.kidGuess, { feedback: `Not ${v.text}! Look closely at the drawing.`, choicesLockedFor: 5 }));
        return setTimeout(() => show(pid, Object.assign({}, demos.kidGuess)), 5000);
      }
      show(pid, Object.assign({}, demos.textInput, { feedback: `"${v.text}"? So close!` }));
      break;
  }
}

function onMessage(sock, state, env) {
  if (env.type === "hello") {
    let pid = env.payload.rejoinToken && tokens.get(env.payload.rejoinToken);
    let token = env.payload.rejoinToken;
    let p = pid && players.find((x) => x.id === pid);
    if (p) { p.isConnected = true; p.name = env.payload.name; p.color = env.payload.color; }
    else {
      pid = randomUUID(); token = randomUUID(); tokens.set(token, pid);
      p = { id: pid, name: env.payload.name, color: env.payload.color, score: 0, isVIP: !players.some((x) => x.isVIP), isConnected: true, isReady: false };
      players.push(p);
    }
    const old = conns.get(pid); if (old && old.sock !== sock) old.sock.destroy();
    conns.set(pid, { sock, clock: [], lastRTT: null });
    state.pid = pid;
    console.log(`[join] ${p.name} (${p.color}, ${env.payload.appVersion})`);
    send(pid, "welcome", { playerID: pid, rejoinToken: token, roomName: ROOM });
    lobby();
    show(pid, menu);
    return;
  }
  const pid = state.pid; if (!pid) return;
  const c = conns.get(pid);
  switch (env.type) {
    case "pong": {
      const t2 = hostNow(), rtt = Math.max(0, t2 - env.payload.hostTime);
      c.clock.push({ rtt, offset: env.payload.peerTime - (env.payload.hostTime + rtt / 2) });
      if (c.clock.length > 50) c.clock.shift();
      c.lastRTT = rtt;
      break;
    }
    case "input": onInput(pid, env); break;
    case "motion": if (Math.random() < 0.05) console.log(`[motion] x=${env.payload.x.toFixed(2)} y=${env.payload.y.toFixed(2)}`); break;
    case "playerOptions": { const p = players.find((x) => x.id === pid); p.isKid = !!env.payload.isKid; if (env.payload.ageBand) p.ageBand = env.payload.ageBand; console.log(`[options] ${p.name}: ${p.ageBand || (p.isKid ? "kid" : "grown-up")}`); lobby(); break; }
    case "setLeader": players.forEach((x) => (x.isVIP = x.id === env.payload.playerID)); lobby(); break;
    case "removePlayer": {
      const me = players.find((x) => x.id === pid), target = env.payload.playerID;
      if (!me || !me.isVIP || target === pid) break;
      send(target, "kick", { reason: "removedByHost", message: `${me.name} removed you from the game.` });
      const tc = conns.get(target); if (tc) tc.sock.end();
      const i = players.findIndex((x) => x.id === target); if (i >= 0) players.splice(i, 1);
      conns.delete(target); lobby(); break;
    }
    case "bye": players.splice(players.findIndex((x) => x.id === pid), 1); conns.delete(pid); lobby(); sock.destroy(); break;
  }
}

setInterval(() => {
  for (const p of players) {
    const c = conns.get(p.id); if (!p.isConnected || !c) continue;
    send(p.id, "ping", { id: ++pingID, hostTime: hostNow(), lastRTT: c.lastRTT ?? undefined });
  }
}, 100);

const server = createServer((req, res) => {
  const path = req.url.split("?")[0];
  if (req.method === "GET" && (path === "/" || path === "/index.html" || path === "/join")) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
    return res.end(page());
  }
  res.writeHead(path === "/favicon.ico" ? 204 : 404); res.end();
});
server.on("upgrade", (req, sock) => {
  if (req.url !== "/ws") return sock.destroy();
  const accept = createHash("sha1").update(req.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  sock.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`);
  sock.setNoDelay(true);
  const state = {};
  const closed = () => {
    if (!state.pid || conns.get(state.pid)?.sock !== sock) return;
    const p = players.find((x) => x.id === state.pid); if (p) { p.isConnected = false; console.log(`[drop] ${p.name}`); }
    conns.delete(state.pid); lobby();
  };
  sock.on("data", parser((text) => { try { onMessage(sock, state, JSON.parse(text)); } catch (e) { console.error(e); } }, () => sock.end()));
  sock.on("close", closed); sock.on("error", closed);
});
server.listen(PORT, () => {
  const ips = Object.values(networkInterfaces()).flat().filter((i) => i && i.family === "IPv4" && !i.internal).map((i) => i.address);
  console.log(`Mock TV "${ROOM}" listening. Open on a phone (same Wi-Fi):`);
  for (const ip of ips.length ? ips : ["localhost"]) console.log(`  http://${ip}:${PORT}/`);
});
