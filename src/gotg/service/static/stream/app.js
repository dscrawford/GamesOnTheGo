// /stream/play/<host>: one of your own hosts, in this tab, over WebRTC. The
// signalling goes to this service, which relays it to the host's bridge; the
// picture, sound and pads go straight between this tab and the host.
// With ?game=<platform>/<id>, that one game ("GOTG game") instead of the host's picker.
import {
  IDLE, arrival, controllerState, heldBack, maskOf, sameState, seat, stateOf, unseat, withOfferAttrs,
} from "./pads.js";
import { fullLabel, HIDE_AFTER_MS, shown, swallowed } from "./bar.js";
import { browserTally, codecString, decodeLabel, decoding, negotiated, statsText } from "./decode.js";
import { asGame, finished, pictureCheck, requestText, waiting, wanted } from "./game.js";
import { offering, problemText } from "./problem.js";
import { touchLabel, touchShown } from "./touch.js";
import { touchpad } from "./touchpad.js";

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
let latched = new Set();
let lastSend = 0;
let udp = "";
let reachTimer = null;
let request = null;
let requestTimer = null;
let pictureTimer = null;
let picture = false;
let retried = false;
let touched = null;
let hideTimer = null;
const TOUCH = window.matchMedia("(pointer: coarse)");
// The on-screen controller's seat key: browser pads are seated by their index, a number.
const ON_SCREEN = "touch";
// The bar's toggle: null until pressed, then what it said, for the rest of the page.
let touchChosen = null;
const screenPad = touchpad($("touchpad"));
// `legacy`: Chrome before RTCRtpScriptTransform.
const CAN = {
  decoder: "VideoDecoder" in window && "OffscreenCanvas" in window,
  transform: "RTCRtpScriptTransform" in window || "createEncodedStreams" in (window.RTCRtpReceiver?.prototype ?? {}),
  legacy: !("RTCRtpScriptTransform" in window),
};
const DECODE_KEY = "gotg.stream.decode";
let decodeChosen = null;
try {
  decodeChosen = localStorage.getItem(DECODE_KEY);
} catch {
  // Storage can be refused; the choice then lasts for the page.
}
let worker = null;
let statsTimer = null;
let lastReport = null;

$("host").textContent = want ? `${want.game} from ${host}` : host;
document.title = want ? `GOTG: ${want.game} from ${host}` : document.title;
const say = (text) => { $("status").textContent = text; };
// Over the video while the host builds or starts the game, rather than a black picture.
const cover = (text) => {
  $("cover").hidden = !text;
  $("cover").textContent = text || "";
};
const told = () => requestText(host, request, want?.builds);

// While a stream runs the bar is out of the keyboard's reach and away after a while.
function fitBar() {
  const streaming = !!pc;
  const now = performance.now();
  $("bar").classList.toggle("away", !shown(streaming, touched, now));
  for (const button of $("bar").querySelectorAll("button")) button.tabIndex = streaming ? -1 : 0;
  clearTimeout(hideTimer);
  if (streaming && touched !== null) hideTimer = setTimeout(fitBar, Math.max(0, HIDE_AFTER_MS - (now - touched)) + 20);
}

function fitDecode() {
  $("decode").hidden = !(CAN.decoder && CAN.transform) || !!pc;
  $("decode").textContent = decodeLabel(decoding(CAN, decodeChosen));
}

function wakeBar() {
  touched = performance.now();
  fitBar();
}

function landscape() {
  try {
    screen.orientation?.lock?.("landscape")?.catch(() => {});
  } catch {
    // Not every browser can lock; the picture still fits either way.
  }
}

function fullscreen() {
  if (document.fullscreenElement) return document.exitFullscreen().catch(() => {});
  const asked = $("stage").requestFullscreen?.({ navigationUI: "hide" });
  if (!asked) return say("This browser has no fullscreen");
  return asked.then(landscape, () => say("Fullscreen needs a tap or a click"));
}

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
  if (said.play && document.documentElement.classList.contains("pad")) $("go").focus();
  say(said.play && kept ? kept : said.text);
  if (!said.play) reachTimer = setTimeout(reach, REACH_MS);
}

async function start() {
  latched = new Set(navigator.getGamepads?.().filter(Boolean).map((p) => p.index) ?? []);
  $("go").hidden = true;
  say("Connecting…");
  const paged = decoding(CAN, decodeChosen) === "page";
  pc = new RTCPeerConnection({ iceServers: [], ...(paged && CAN.legacy ? { encodedInsertableStreams: true } : {}) });
  document.activeElement?.blur();
  wakeBar();
  fitDecode();
  fitTouch();
  const video = pc.addTransceiver("video", { direction: "recvonly" });
  if (paged) decodeHere(video.receiver);
  pc.addTransceiver("audio", { direction: "recvonly" });
  pads = pc.createDataChannel("moonlight.control.controller", { ordered: false, maxRetransmits: 0 });
  pads.binaryType = "arraybuffer";
  pads.onopen = () => { for (const [index] of seats) announce(index); };
  const media = new MediaStream();
  $("screen").srcObject = media;
  // A pad press is not a user gesture, so a stream started with one may not be
  // let play sound: play muted then, with a button to turn it on.
  $("screen").play().catch(() => {
    $("screen").muted = true;
    $("sound").hidden = false;
    $("screen").play().catch(() => {});
  });
  pc.ontrack = (event) => {
    media.addTrack(event.track);
    // Play what arrives now rather than buffer for smoothness: this is a game.
    if ("jitterBufferTarget" in event.receiver) event.receiver.jitterBufferTarget = 0;
  };
  pc.onconnectionstatechange = () => {
    const state = pc?.connectionState;
    if (state === "connected") {
      say(waiting(request) ? told() : "Waiting for the picture…");
      watchPicture(Date.now());
    }
    if (state === "failed") {
      const ports = udp ? `UDP ${udp}` : "the bridge's UDP ports";
      // No STUN: a browser off the host's LAN and tailnet fails the same way as a closed port.
      stop(
        `The connection to ${host} failed: ${ports} has to be open on it, ` +
          "and this device must be on the home network or the tailnet.",
      );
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
  const answer = await response.text();
  showPicture(answer);
  await pc.setRemoteDescription({ type: "answer", sdp: answer });
  $("stop").hidden = false;
  watchStats(negotiated(answer)?.name || "");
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
    if (pc.connectionState === "connected" && picture) say("Playing");
  }
  requestTimer = setTimeout(watch, REQUEST_MS);
}

function letGo(reason = "closed in the browser") {
  clearTimeout(requestTimer);
  if (request && !finished(request)) {
    fetch(`${requests}/${request.id}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ state: "ended", reason }),
      credentials: "same-origin",
      keepalive: true,
    }).catch(() => {});
  }
  request = null;
  cover("");
}

// The receiver's encoded frames go to a worker, which decodes them itself.
function decodeHere(receiver) {
  worker = new Worker(new URL("decode-worker.js", import.meta.url), { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.stats) $("stats").textContent = statsText(data.stats);
    if (data.fallback) browserDecodes(data.fallback);
  };
  worker.onerror = (event) => browserDecodes(event.message || "the decoder did not load");
  if (CAN.legacy) {
    const { readable, writable } = receiver.createEncodedStreams();
    worker.postMessage({ readable, writable }, [readable, writable]);
  } else {
    receiver.transform = new RTCRtpScriptTransform(worker, {});
  }
}

// Once the answer names the codec, the worker gets a canvas over the video to draw on.
function showPicture(answer) {
  if (!worker) return;
  const video = negotiated(answer);
  const size = mode();
  const canvas = document.createElement("canvas");
  canvas.id = "picture";
  $("screen").after(canvas);
  const surface = canvas.transferControlToOffscreen();
  worker.postMessage(
    { canvas: surface, config: { name: video?.name || "", codec: codecString(video, size), width: size.width, height: size.height } },
    [surface],
  );
}

// The worker passes the frames on from here, so the <video> under the canvas has the picture.
function browserDecodes(why) {
  console.warn(`GOTG: the browser decodes this stream (${why})`);
  $("picture")?.remove();
  lastReport = null;
}

function watchStats(name) {
  clearInterval(statsTimer);
  statsTimer = setInterval(async () => {
    const peer = pc;
    // The worker says its own while its canvas is up.
    if (!peer || $("picture")) return;
    let report = null;
    (await peer.getStats().catch(() => [])).forEach((r) => {
      if (r.type === "inbound-rtp" && r.kind === "video") report = r;
    });
    if (!report || peer !== pc) return;
    $("stats").textContent = statsText({ name, ...browserTally(lastReport, report) });
    lastReport = report;
  }, 1000);
}

async function videoPackets(peer) {
  let packets = 0;
  (await peer.getStats()).forEach((report) => {
    if (report.type === "inbound-rtp" && report.kind === "video") packets += report.packetsReceived || 0;
  });
  return packets;
}

// "Playing" is said once video arrives; a launch that sends none is started once more.
function watchPicture(since) {
  clearTimeout(pictureTimer);
  pictureTimer = setTimeout(async () => {
    const peer = pc;
    if (!peer) return;
    const packets = await videoPackets(peer).catch(() => 0);
    if (peer !== pc) return;
    const verdict = pictureCheck(packets, Date.now() - since, retried);
    if (verdict === "ok") {
      picture = true;
      if (!waiting(request)) say("Playing");
    } else if (verdict === "wait") {
      watchPicture(since);
    } else if (verdict === "retry") {
      retried = true;
      teardown("no picture reached the browser; started again");
      say(`${host} sent no picture; starting it again…`);
      start().catch((error) => stop(`Could not start: ${error.message}`));
    } else {
      stop(`${host} could not start the picture, twice. Try again in a moment.`);
    }
  }, 1000);
}

function teardown(reason) {
  letGo(reason);
  if (streamUrl) {
    fetch(streamUrl, { method: "DELETE", credentials: "same-origin", keepalive: true }).catch(() => {});
  }
  streamUrl = null;
  pc?.close();
  pc = null;
  worker?.terminate();
  worker = null;
  $("picture")?.remove();
  clearInterval(statsTimer);
  lastReport = null;
  $("stats").textContent = "";
  fitDecode();
  pads = null;
  sent = new Map();
  $("screen").srcObject = null;
  $("screen").muted = false;
  $("sound").hidden = true;
  clearTimeout(pictureTimer);
  picture = false;
  fitTouch();
  fitBar();
}

function stop(reason) {
  teardown();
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

const inHand = () => [...seats.keys()].filter((key) => key !== ON_SCREEN).length;

function showPads() {
  const held = inHand();
  if (held) $("pads").textContent = `${held} controller${held > 1 ? "s" : ""}`;
  else $("pads").textContent = seats.has(ON_SCREEN) ? "Touch controls" : "No controller: press a button";
}

// `pads` is counted before a new pad is seated, so that pad takes the seat the controller gives up.
function fitTouch(pads = inHand()) {
  const show = touchShown({ streaming: !!pc, coarse: TOUCH.matches, pads, chosen: touchChosen });
  $("touchpad").hidden = !show;
  $("touch").hidden = !pc;
  $("touch").textContent = touchLabel(show);
  if (show && !seats.has(ON_SCREEN)) {
    seats = seat(seats, ON_SCREEN);
    if (seats.has(ON_SCREEN)) announce(ON_SCREEN);
  } else if (!show && seats.has(ON_SCREEN)) {
    screenPad.release();
    const number = seats.get(ON_SCREEN);
    seats = unseat(seats, ON_SCREEN);
    sent.delete(ON_SCREEN);
    send(controllerState(number, maskOf(seats), IDLE));
  }
  showPads();
}

window.addEventListener("gamepadconnected", (event) => {
  if (!seats.has(event.gamepad.index)) fitTouch(inHand() + 1);
  seats = seat(seats, event.gamepad.index);
  if (seats.has(event.gamepad.index)) announce(event.gamepad.index);
  showPads();
});

window.addEventListener("gamepaddisconnected", (event) => {
  const number = seats.get(event.gamepad.index);
  seats = unseat(seats, event.gamepad.index);
  sent.delete(event.gamepad.index);
  if (number !== undefined) send(controllerState(number, maskOf(seats), IDLE));
  fitTouch();
});

function poll(now) {
  const resend = now - lastSend > RESEND_MS;
  for (const pad of navigator.getGamepads()) {
    if (!pad || !seats.has(pad.index) || pad.mapping !== "standard") continue;
    let state;
    ({ latched, state } = heldBack(latched, pad.index, stateOf(pad)));
    if (resend || !sameState(state, sent.get(pad.index))) {
      send(controllerState(seats.get(pad.index), maskOf(seats), state));
      sent.set(pad.index, state);
    }
  }
  if (seats.has(ON_SCREEN)) {
    const state = stateOf(screenPad.pad());
    if (resend || !sameState(state, sent.get(ON_SCREEN))) {
      send(controllerState(seats.get(ON_SCREEN), maskOf(seats), state));
      sent.set(ON_SCREEN, state);
    }
  }
  if (resend) lastSend = now;
  requestAnimationFrame(poll);
}

$("go").addEventListener("click", () => {
  retried = false;
  // A tap on Play is the gesture fullscreen needs; a pad's press is not, and is refused quietly.
  if (TOUCH.matches && !document.fullscreenElement) $("stage").requestFullscreen?.({ navigationUI: "hide" })?.then(landscape, () => {});
  start().catch((error) => stop(`Could not start: ${error.message}`));
});
$("stop").addEventListener("click", () => stop());
$("full").addEventListener("click", fullscreen);
// Takes effect at the next Play: a stream keeps the decoder it started with.
$("decode").addEventListener("click", () => {
  decodeChosen = decoding(CAN, decodeChosen) === "page" ? "browser" : "page";
  try {
    localStorage.setItem(DECODE_KEY, decodeChosen);
  } catch {
    // Kept for this page only.
  }
  fitDecode();
});
$("touch").addEventListener("click", () => {
  touchChosen = $("touchpad").hidden;
  fitTouch();
});
document.addEventListener("fullscreenchange", () => { $("full").textContent = fullLabel(!!document.fullscreenElement); });
// Android's pad keys would walk and press the bar mid-game; touch and the mouse still reach it.
for (const kind of ["keydown", "keypress", "keyup"]) {
  window.addEventListener(kind, (event) => {
    if (!swallowed(event.key, !!pc)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);
}
$("stage").addEventListener("pointerdown", wakeBar);
$("stage").addEventListener("pointermove", (event) => { if (event.pointerType === "mouse") wakeBar(); });
$("bar").addEventListener("click", () => { if (pc) document.activeElement?.blur(); });
$("sound").addEventListener("click", () => {
  $("screen").muted = false;
  $("sound").hidden = true;
});
window.addEventListener("pagehide", () => stop());
// The pad drives this bar until a stream starts. /ui/ ships in another image,
// so the page still plays when it cannot load the module.
import("../../../ui/js/steamhid.js").catch(() => {});
import("../../../ui/js/gamepad.js").then(({ padNav }) => padNav({
  root: $("bar"),
  active: () => !pc,
  home: () => [$("go"), $("full")].find((b) => !b.hidden && !b.disabled),
  on: {
    b: () => {
      if (want) location.href = `../../ui/#/game/${want.game.split("/").map(encodeURIComponent).join("/")}`;
      else history.back();
    },
  },
})).catch(() => {});
showPads();
fitDecode();
$("go").disabled = true;
say("Asking whether this host is offering browser play…");
reach();
requestAnimationFrame(poll);
