// /stream/play/<host>?game=<platform>/<id>: the request (docs/streaming-per-game.md §2)
// and the offer that has the bridge start "GOTG game", which claims it. No fetching here.

/** `?game=n64/usa.zelda[&variant=v][&builds=1]`, or null for the host's picker. */
export function wanted(search) {
  const q = new URLSearchParams(search);
  const game = q.get("game") || "";
  if (!/^[a-z0-9][a-z0-9_-]{0,15}\/[a-z]{3,5}\.[a-z0-9][a-z0-9_]*$/.test(game)) return null;
  return { game, variant: q.get("variant") || "", builds: q.get("builds") === "1" };
}

/** The offer, asking the bridge for "GOTG game" rather than the picker. */
export function asGame(sdp) {
  const nl = sdp.includes("\r\n") ? "\r\n" : "\n";
  const lines = sdp.split(nl).filter((l) => !l.startsWith("a=x-gotg-app:"));
  const at = lines.findIndex((l) => l.startsWith("m="));
  lines.splice(at < 0 ? lines.length : at, 0, "a=x-gotg-app:game");
  return lines.join(nl);
}

/** What a request's state reads as (§2's states); `builds`: the host builds the game first. */
export function requestText(host, record, builds = false) {
  if (!record) return "";
  const why = record.reason ? `: ${record.reason}` : "";
  switch (record.state) {
    case "pending": return `Asking ${host} to start the game…`;
    case "claimed":
      if (builds && !record.reason) return `${host} is building the game first; a few minutes the first time`;
      return `${host} is starting the game${why}`;
    case "playing": return "Playing";
    case "refused": return `${host} refused${why}`;
    case "ended": return `The game ended${why}`;
    default: return "";
  }
}

/** Whether the picture is not the game yet: the cover stays over the video until the host says "playing". */
export const waiting = (record) => !!record && (record.state === "pending" || record.state === "claimed");

/** Whether a request is over, so the page stops asking after it. */
export const finished = (record) => !!record && (record.state === "ended" || record.state === "refused");

/** How long a connected stream may go with no video before it counts as having none. */
export const PICTURE_MS = 8000;

/**
 * A connected stream's picture: "ok" once video packets came, "wait" for a while, then
 * "retry" once and "give up" after that (node3: a launch now and then sends none at all).
 */
export function pictureCheck(packets, waitedMs, retried, limitMs = PICTURE_MS) {
  if (packets > 0) return "ok";
  if (waitedMs < limitMs) return "wait";
  return retried ? "give up" : "retry";
}
