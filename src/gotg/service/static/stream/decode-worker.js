// The page's own video decoder: the receiver's encoded frames into a VideoDecoder,
// each picture drawn as it comes out. A worker, so a busy page never holds a frame.
// When it cannot go on it passes the frames through and the browser decodes them.
import { gate, tally } from "./decode.js";

let canvas = null;
let paint = null;
let config = null;
let ready = null;
let decoder = null;
let needKey = true;
let passing = false;
let hardware = null;
let dropped = 0;
let frames = [];
let size = { width: 0, height: 0 };
let since = performance.now();
// When each frame went in, by timestamp, to time its decode.
const sent = new Map();

function pass(reason) {
  if (passing) return;
  passing = true;
  if (decoder && decoder.state !== "closed") decoder.close();
  decoder = null;
  postMessage({ fallback: reason });
}

function shown(frame) {
  const at = sent.get(frame.timestamp);
  sent.delete(frame.timestamp);
  frames.push({ ms: at === undefined ? undefined : performance.now() - at });
  if (canvas.width !== frame.displayWidth || canvas.height !== frame.displayHeight) {
    canvas.width = frame.displayWidth;
    canvas.height = frame.displayHeight;
  }
  size = { width: frame.displayWidth, height: frame.displayHeight };
  paint.drawImage(frame, 0, 0);
  frame.close();
}

async function supported(wanted) {
  try {
    const answer = await VideoDecoder.isConfigSupported(wanted);
    return answer.supported ? wanted : null;
  } catch {
    return null;
  }
}

async function configure() {
  const base = { codec: config.codec, codedWidth: config.width, codedHeight: config.height, optimizeForLatency: true };
  let chosen = await supported({ ...base, hardwareAcceleration: "prefer-hardware" });
  hardware = !!chosen;
  chosen ||= await supported(base);
  if (!chosen) return pass(`this browser cannot decode ${config.codec}`);
  decoder = new VideoDecoder({ output: shown, error: (error) => pass(`the decoder stopped: ${error.message}`) });
  decoder.configure(chosen);
  config.chosen = chosen;
}

function feed(frame, transformer) {
  const verdict = gate(needKey, frame.type, decoder.decodeQueueSize);
  needKey = verdict.needKey;
  if (verdict.reset) {
    // No way to ask for a key frame (older Chrome): the browser's decoder can.
    if (!transformer?.sendKeyFrameRequest) return pass("the decoder fell behind");
    decoder.reset();
    decoder.configure(config.chosen);
    sent.clear();
    transformer.sendKeyFrameRequest().catch(() => {});
  }
  if (!verdict.decode) {
    if (frame.type !== "empty") dropped += 1;
    return;
  }
  // RTP's 90 kHz clock, in the microseconds WebCodecs counts.
  const stamp = Math.round(((frame.getMetadata?.().rtpTimestamp ?? frame.timestamp) * 1000) / 90);
  sent.set(stamp, performance.now());
  if (sent.size > 120) sent.delete(sent.keys().next().value);
  try {
    decoder.decode(new EncodedVideoChunk({ type: frame.type, timestamp: stamp, data: frame.data }));
  } catch (error) {
    pass(`the decoder refused a frame: ${error.message}`);
  }
}

function report() {
  const now = performance.now();
  if (now - since < 1000) return;
  postMessage({ stats: { ...tally(frames, (now - since) / 1000), ...size, dropped, hardware, name: config.name } });
  frames = [];
  since = now;
}

async function run(readable, writable, transformer) {
  await ready;
  if (!passing) await configure();
  const reader = readable.getReader();
  const writer = writable.getWriter();
  for (;;) {
    const { value: frame, done } = await reader.read();
    if (done) break;
    if (passing) {
      await writer.write(frame).catch(() => {});
      continue;
    }
    feed(frame, transformer);
    if (passing) await writer.write(frame).catch(() => {});
    else report();
  }
}

let begin;
ready = new Promise((done) => { begin = done; });

self.onmessage = (event) => {
  const said = event.data;
  if (said.canvas) {
    canvas = said.canvas;
    paint = canvas.getContext("2d", { alpha: false, desynchronized: true });
    config = said.config;
    begin();
  }
  // createEncodedStreams (Chrome before RTCRtpScriptTransform) hands the streams over itself.
  if (said.readable) run(said.readable, said.writable, null).catch((error) => pass(error.message));
};

self.onrtctransform = (event) => {
  const t = event.transformer;
  run(t.readable, t.writable, t).catch((error) => pass(error.message));
};
