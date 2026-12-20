// Pure logic, no DOM: a game one of the person's machines installs, asked for from this page.
// The picker's HostInstall (src/ui/gotg_ui/stream_install.py), word for word.
import { built } from "./stream.js";

export const POLL_MS = 2000;
// A host that restarted mid-install leaves its request claimed for ever.
export const QUIET_MS = 600_000;
const RUNNING = ["asking", "pending", "claimed"];
const KNOWN = [...RUNNING, "playing", "ended", "refused"];

/** Asked for at `now` (ms), the quiet clock's start. `variant` is "" for the default build. */
export const begun = (host, game, title, now, variant = "") =>
  ({ host, game, title, variant, id: null, state: "asking", reason: "", heardAt: now });

export const running = (s) => RUNNING.includes(s.state);
export const stale = (s, now) => running(s) && now - s.heardAt > QUIET_MS;
export const going = (s, now) => running(s) && !stale(s, now);
/** Whether it ended with the game on that host. */
export const ready = (s) => s.state === "ended" || s.state === "playing";

/** The POST's answer: the request's record, or an Error when it could not be made. */
export function posted(s, answer, now) {
  if (answer instanceof Error || !answer || typeof answer.id !== "string") {
    const why = answer instanceof Error && answer.message ? answer.message : "the request did not reach the GOTG service";
    return { ...s, state: "refused", reason: why, heardAt: now };
  }
  return heard({ ...s, id: answer.id, state: "pending", heardAt: now }, answer, now);
}

/** A read of the request; nothing, garbage or no change keeps the quiet clock running. */
export function heard(s, record, now) {
  if (!running(s) || !record || typeof record !== "object") return s;
  const state = record.state;
  const reason = record.reason || "";
  if (!KNOWN.includes(state) || typeof reason !== "string") return s;
  if (state === s.state && reason === s.reason) return s;
  return { ...s, state, reason, heardAt: now };
}

/** The progress chip's sentence. */
export function words(s, now) {
  if (stale(s, now)) return `${s.host} stopped answering about ${s.title}`;
  if (s.state === "asking" || s.state === "pending") return `${s.host}: asking to install ${s.title}`;
  if (s.state === "claimed") return [`${s.host}: installing ${s.title}`, s.reason].filter(Boolean).join(" · ");
  if (ready(s)) return `${s.title} is ready on ${s.host}`;
  return `${s.host} did not install ${s.title}${s.reason ? `: ${s.reason}` : ""}`;
}

/** The chip's class: asking, installing, ready, failed. */
export function tone(s, now) {
  if (stale(s, now) || s.state === "refused") return "failed";
  if (ready(s)) return "ready";
  return s.state === "claimed" ? "installing" : "asking";
}

/** The person's own live machines that run this game but lack `variant`'s build and are asked to install it
 * (not the cluster, whose first play builds it). hosts: GET /stream/hosts?game= (v2). */
export function targets(hosts, variant = "", now = Date.now() / 1000) {
  return hosts.filter((x) => !x.shared && x.expires_at > now && (x.protocol || 0) >= 1 && !x.builds_on_play
    && x.game && x.game.runnable && !built(x.game, variant));
}
