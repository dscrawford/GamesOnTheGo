// /stream/play/<host>: one of your own hosts, in this tab, over WebRTC. The
// signalling goes to this service, which relays it to the host's bridge; the
// picture, sound and pads go straight between this tab and the host.
// With ?game=<platform>/<id>, that one game ("GOTG game") instead of the host's picker.
import {
  IDLE, arrival, controllerState, maskOf, sameState, seat, stateOf, unseat, withOfferAttrs,
} from "./pads.js";
import { asGame, finished, requestText, waiting, wanted } from "./game.js";
import { offering, problemText } from "./problem.js";

const $ = (id) => document.getElementById(id);
const host = decodeURIComponent(location.pathname.replace(/\/+$/, "").split("/").pop());
const signal = `${encodeURIComponent(host)}/webrtc`;
// A lost pad packet is not resent, so an unchanged state is repeated this often.
const RESEND_MS = 100;
// How often a host that is not offering browser play is asked again.
const REACH_MS = 15000;
// How often a game's request is asked how it is going.
const REQUEST_MS = 2000;
const want = wanted(location.search);
// Relative to /stream/play/<host>, so a path prefix survives.
const requests = "../requests";

let pc = null;
let pads = null;
let streamUrl = null;
let seats = new Map();
let sent = new Map();
let lastSend = 0;
let udp = "";
let reachTimer = null;
let request = null;
let requestTimer = null;

$("host").textContent = want ? `${want.game} from ${host}` : host;
document.title = want ? `GOTG: ${want.game} from ${host}` : document.title;
const say = (text) => { $("status").textContent = text; };
// Over the video while the host builds or starts the game, rather than a black picture.
const cover = (text) => {
  $("cover").hidden = !text;
  $("cover").textContent = text || "";
};
const told = () => requestText(host, request, want?.builds);

function mode() {
  const scale = Math.min(window.devicePixelRatio || 1, 2);
  const width = Math.min(1920, Math.round((screen.width * scale) / 8) * 8);
  const height = Math.min(1080, Math.round((screen.height * scale) / 8) * 8);
  return { width, height, fps: 60, bitrate: 20000 };
}

async function gathered(peer) {
  if (peer.iceGatheringState === "complete") return;
  // Host candidates on a LAN come in milliseconds; a second is generous.
  await new Promise((done) => {
    const finish = () => peer.iceGatheringState === "complete" && done();
    peer.addEventListener("icegatheringstatechange", finish);
    setTimeout(done, 1000);
  });
}

async function refusal(response) {
  return problemText(response.status, response.headers.get("Content-Type"), await response.text());
}

// Play is offered only once the service has reached the host's bridge.
// `kept`: what a stream that just ended said, shown while Play is still offered.
async function reach(kept = "") {
  clearTimeout(reachTimer);
  if (pc) return;
  let said;
  try {
    const response = await fetch(`${encodeURIComponent(host)}/reach`, { credentials: "same-origin" });
    if (!response.ok) {
      offer({ play: false, text: await refusal(response) }, kept);
      return;
    }
    said = offering(host, await response.json(), !!want);
  } catch (error) {
    said = { play: false, text: `The GOTG service did not answer (${error.message}).` };
  }
  offer(said, kept);
}

function offer(said, kept) {
  if (pc) return;
  udp = said.udp || "";
  $("go").disabled = !said.play;
  say(said.play && kept ? kept : said.text);
  if (!said.play) reachTimer = setTimeout(reach, REACH_MS);
}

async function start() {
  $("go").hidden = true;
  say("Connecting…");
  pc = new RTCPeerConnection({ iceServers: [] });
  pc.addTransceiver("video", { direction: "recvonly" });
  pc.addTransceiver("audio", { direction: "recvonly" });
  pads = pc.createDataChannel("moonlight.control.controller", { ordered: false, maxRetransmits: 0 });
  pads.binaryType = "arraybuffer";
  pads.onopen = () => { for (const [index] of seats) announce(index); };
  const media = new MediaStream();
  $("screen").srcObject = media;
  pc.ontrack = (event) => {
    media.addTrack(event.track);
    // Play what arrives now rather than buffer for smoothness: this is a game.
    if ("jitterBufferTarget" in event.receiver) event.receiver.jitterBufferTarget = 0;
  };
  pc.onconnectionstatechange = () => {
    const state = pc?.connectionState;
    if (state === "connected") say(waiting(request) ? told() : "Playing");
    if (state === "failed") {
      const ports = udp ? `UDP ${udp}` : "the bridge's UDP ports";
      stop(`The connection to ${host} failed: ${ports} has to be open on it, from this network.`);
    }
    if (state === "disconnected") say("Reconnecting…");
  };

  if (want && !(await ask())) return;
  const offer = await pc.createOffer();
  await pc.setLocalDescription(offer);
  await gathered(pc);
  const sdp = withOfferAttrs(pc.localDescription.sdp, mode());
  let response;
  try {
    response = await fetch(signal, {
      method: "POST",
      headers: { "Content-Type": "application/sdp" },
      body: want ? asGame(sdp) : sdp,
      credentials: "same-origin",
    });
  } catch (error) {
    stop(`The GOTG service did not answer (${error.message}).`);
    return;
  }
  if (response.status !== 201) {
    stop(await refusal(response));
    return;
  }
  const where = response.headers.get("Location");
  streamUrl = where ? new URL(where, response.url).href : null;
  await pc.setRemoteDescription({ type: "answer", sdp: await response.text() });
  $("stop").hidden = false;
}

// Posts the game's request before the bridge starts "GOTG game", which claims it.
async function ask() {
  say(`Asking ${host} for ${want.game}…`);
  let response;
  try {
    response = await fetch(requests, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ host, game: want.game, client: "browser", ...(want.variant ? { variant: want.variant } : {}) }),
      credentials: "same-origin",
    });
  } catch (error) {
    stop(`The GOTG service did not answer (${error.message}).`);
    return false;
  }
  if (!response.ok) {
    stop(await refusal(response));
    return false;
  }
  request = await response.json();
  cover(told());
  watch();
  return true;
}

async function watch() {
  clearTimeout(requestTimer);
  if (!request || finished(request)) return;
  try {
    const response = await fetch(`${requests}/${request.id}`, { credentials: "same-origin" });
    if (response.ok) request = await response.json();
  } catch {
    // Asked again on the next tick; the stream does not depend on it.
  }
  if (!pc) return;
  if (finished(request)) {
    stop(requestText(host, request));
    return;
  }
  // The picture is the game once the host says "playing"; until then it is the cover's.
  if (waiting(request)) {
    say(told());
    cover(told());
  } else {
    cover("");
    if (pc.connectionState === "connected") say("Playing");
  }
  requestTimer = setTimeout(watch, REQUEST_MS);
}

function letGo() {
  clearTimeout(requestTimer);
  if (request && !finished(request)) {
    fetch(`${requests}/${request.id}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ state: "ended", reason: "closed in the browser" }),
      credentials: "same-origin",
      keepalive: true,
    }).catch(() => {});
  }
  request = null;
  cover("");
}

function stop(reason) {
  letGo();
  if (streamUrl) {
    fetch(streamUrl, { method: "DELETE", credentials: "same-origin", keepalive: true }).catch(() => {});
  }
  streamUrl = null;
  pc?.close();
  pc = null;
  pads = null;
  sent = new Map();
  $("screen").srcObject = null;
  $("stop").hidden = true;
  $("go").hidden = false;
  say(reason || "Stopped");
  reach(reason || "Stopped");
}

function send(bytes) {
  if (pads?.readyState === "open") pads.send(bytes);
}

function announce(index) {
  const number = seats.get(index);
  send(arrival(number));
  send(controllerState(number, maskOf(seats), IDLE));
}

function showPads() {
  $("pads").textContent = seats.size ? `${seats.size} controller${seats.size > 1 ? "s" : ""}` : "No controller: press a button";
}

window.addEventListener("gamepadconnected", (event) => {
  seats = seat(seats, event.gamepad.index);
  if (seats.has(event.gamepad.index)) announce(event.gamepad.index);
  showPads();
});

window.addEventListener("gamepaddisconnected", (event) => {
  const number = seats.get(event.gamepad.index);
  seats = unseat(seats, event.gamepad.index);
  sent.delete(event.gamepad.index);
  if (number !== undefined) send(controllerState(number, maskOf(seats), IDLE));
  showPads();
});

function poll(now) {
  const resend = now - lastSend > RESEND_MS;
  for (const pad of navigator.getGamepads()) {
    if (!pad || !seats.has(pad.index) || pad.mapping !== "standard") continue;
    const state = stateOf(pad);
    if (resend || !sameState(state, sent.get(pad.index))) {
      send(controllerState(seats.get(pad.index), maskOf(seats), state));
      sent.set(pad.index, state);
    }
  }
  if (resend) lastSend = now;
  requestAnimationFrame(poll);
}

$("go").addEventListener("click", () => start().catch((error) => stop(`Could not start: ${error.message}`)));
$("stop").addEventListener("click", () => stop());
$("full").addEventListener("click", () => $("stage").requestFullscreen?.());
window.addEventListener("pagehide", () => stop());
showPads();
$("go").disabled = true;
say("Asking whether this host is offering browser play…");
reach();
requestAnimationFrame(poll);
