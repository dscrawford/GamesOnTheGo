// Decoding the stream's video in the page (WebCodecs) rather than in the browser's
// WebRTC pipeline: which codec was agreed, what to feed the decoder, what to say.
// Pure: no DOM, no decoder, so node can test it.

// Frames waiting in the decoder before it counts as behind: a game shows the newest or nothing.
export const MAX_QUEUE = 3;

const NAMES = { H264: "H.264", H265: "H.265", AV1: "AV1", VP8: "VP8", VP9: "VP9" };

// ITU-T H.264 Table A-1: [level_idc, MaxFS (macroblocks), MaxMBPS].
const H264_LEVELS = [
  [0x1f, 3600, 108000], [0x20, 5120, 216000], [0x28, 8192, 245760], [0x2a, 8704, 522240],
  [0x32, 22080, 589824], [0x33, 36864, 983040], [0x34, 36864, 2073600],
];
// ITU-T H.265 Table A.8: [30 x level, MaxLumaPs, MaxLumaSr].
const H265_LEVELS = [
  [93, 983040, 33177600], [120, 2228224, 66846720], [123, 2228224, 133693440],
  [150, 8912896, 267386880], [153, 8912896, 534773760], [156, 8912896, 1069547520],
];
// AV1 Annex A.3: [seq_level_idx, MaxPicSize, MaxDisplayRate].
const AV1_LEVELS = [
  [4, 665856, 19975680], [5, 1065024, 31950720], [8, 2359296, 70778880], [9, 2359296, 141557760],
  [12, 8912896, 267386880], [13, 8912896, 534773760], [14, 8912896, 1069547520],
];

const level = (table, size, rate) => (table.find(([, s, r]) => size <= s && rate <= r) || table.at(-1))[0];

/** The video codec an SDP answer settled on: `{name, fmtp}`, or null when it has none. */
export function negotiated(sdp) {
  const lines = sdp.split(/\r?\n/);
  const at = lines.findIndex((l) => l.startsWith("m=video "));
  if (at < 0) return null;
  const end = lines.findIndex((l, i) => i > at && l.startsWith("m="));
  const section = lines.slice(at, end < 0 ? lines.length : end);
  for (const pt of section[0].split(" ").slice(3)) {
    const map = section.find((l) => l.startsWith(`a=rtpmap:${pt} `));
    const name = map?.split(" ")[1]?.split("/")[0].toUpperCase();
    // rtx, red and ulpfec carry another payload's repairs, never the picture.
    if (!name || !(name in NAMES)) continue;
    const fmtp = {};
    const params = section.find((l) => l.startsWith(`a=fmtp:${pt} `))?.slice(`a=fmtp:${pt} `.length) || "";
    for (const pair of params.split(";")) {
      const [key, value] = pair.trim().split("=");
      if (key) fmtp[key.toLowerCase()] = value ?? "";
    }
    return { name, fmtp };
  }
  return null;
}

/**
 * The WebCodecs codec string for it at this size. The level is a promise about the
 * heaviest frame: one below the stream's own makes Chrome decode in software.
 */
export function codecString(video, { width, height, fps }) {
  if (!video) return null;
  const pixels = width * height;
  switch (video.name) {
    case "H264": {
      const profile = /^[0-9a-f]{6}$/i.test(video.fmtp["profile-level-id"] || "")
        ? video.fmtp["profile-level-id"].slice(0, 4).toLowerCase()
        : "42e0";
      const blocks = Math.ceil(width / 16) * Math.ceil(height / 16);
      // avc3: the parameter sets come in the stream (Annex B), as WebRTC carries them.
      return `avc3.${profile}${level(H264_LEVELS, blocks, blocks * fps).toString(16).padStart(2, "0")}`;
    }
    case "H265": {
      const main10 = video.fmtp["profile-id"] === "2";
      return `hev1.${main10 ? "2.4" : "1.6"}.L${level(H265_LEVELS, pixels, pixels * fps)}.B0`;
    }
    case "AV1": {
      const profile = /^[0-2]$/.test(video.fmtp.profile || "") ? video.fmtp.profile : "0";
      return `av01.${profile}.${String(level(AV1_LEVELS, pixels, pixels * fps)).padStart(2, "0")}M.08`;
    }
    case "VP8": return "vp8";
    case "VP9": return "vp09.00.41.08";
    default: return null;
  }
}

/**
 * Whether a frame goes to the decoder. Nothing decodes before a key frame, and a
 * decoder that has fallen behind is emptied and waits for the next one.
 * -> {decode, needKey, reset}: `reset` empties the decoder and asks the host for a key frame.
 */
export function gate(needKey, type, queued, max = MAX_QUEUE) {
  if (type === "empty") return { decode: false, needKey, reset: false };
  if (type === "key") return { decode: true, needKey: false, reset: false };
  if (needKey) return { decode: false, needKey: true, reset: false };
  if (queued > max) return { decode: false, needKey: true, reset: true };
  return { decode: true, needKey: false, reset: false };
}

/** Where the picture is decoded: "page" needs WebCodecs and the receiver's encoded frames. */
export function decoding({ decoder, transform }, chosen) {
  return decoder && transform && chosen !== "browser" ? "page" : "browser";
}

/** The bar's decoder button: where the next Play decodes. A press switches it. */
export function decodeLabel(where) {
  return where === "page" ? "Decoder: GOTG" : "Decoder: browser";
}

/** One second of the page's own decoding, from what each frame took. */
export function tally(frames, seconds) {
  const decoded = frames.filter((f) => f.ms !== undefined);
  return {
    fps: seconds > 0 ? Math.round(decoded.length / seconds) : 0,
    decodeMs: decoded.length ? decoded.reduce((sum, f) => sum + f.ms, 0) / decoded.length : 0,
  };
}

/** The same from two readings of the browser's inbound-rtp video report. */
export function browserTally(before, after) {
  const frames = (after.framesDecoded || 0) - (before?.framesDecoded || 0);
  const spent = (after.totalDecodeTime || 0) - (before?.totalDecodeTime || 0);
  return {
    fps: Math.round(after.framesPerSecond || 0),
    decodeMs: frames > 0 ? (spent / frames) * 1000 : 0,
    dropped: after.framesDropped || 0,
    width: after.frameWidth || 0,
    height: after.frameHeight || 0,
    hardware: after.powerEfficientDecoder ?? null,
    decoder: after.decoderImplementation || "",
  };
}

/** The bar's stats: "H.264 1920x1080, 60 fps, decode 2.1 ms, hardware, 0 dropped". */
export function statsText({ name, width, height, fps, decodeMs, hardware, dropped, decoder }) {
  const parts = [];
  if (name || width) parts.push([NAMES[name] || name, width ? `${width}x${height}` : ""].filter(Boolean).join(" "));
  parts.push(`${fps} fps`, `decode ${decodeMs.toFixed(1)} ms`);
  if (hardware !== null && hardware !== undefined) parts.push(hardware ? "hardware" : "software");
  if (decoder) parts.push(decoder);
  parts.push(`${dropped} dropped`);
  return parts.join(", ");
}
