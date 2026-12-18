// What the page says when the service answers no: one sentence, never a page of
// markup. Behind Cloudflare an origin's error can arrive as Cloudflare's HTML.
const LONGEST = 300;

export function problemText(status, contentType, text) {
  if (status === 401) return "Sign in on the GOTG site first, then come back to this page.";
  const kind = (contentType || "").split(";")[0].trim();
  if (kind === "application/json") {
    try {
      const said = JSON.parse(text).error;
      if (typeof said === "string" && said) return capital(said);
    } catch {
      // Not the service's problem shape; say the status instead.
    }
  }
  const line = (text || "").trim().replace(/\s+/g, " ");
  if (kind === "text/plain" && line && line.length <= LONGEST && !line.includes("<")) return capital(line);
  return `The GOTG service answered ${status}${status >= 500 ? ": try again in a minute" : ""}.`;
}

// `reach`'s answer, as whether Play is offered and what the status line says.
// `game`: one game is asked for, which an older bridge would answer with the picker.
export function offering(host, reach, game = false) {
  if (reach?.reachable && game && !reach.game) {
    return { play: false, text: `${host}'s browser bridge is older: it streams its GOTG picker only`, udp: "" };
  }
  if (reach?.reachable) return { play: true, text: "Not connected", udp: reach.udp || "" };
  const why = reach?.error ? `: ${reach.error}` : "";
  return { play: false, text: `${host} is not offering browser play${why}`, udp: "" };
}

const capital = (text) => text.charAt(0).toUpperCase() + text.slice(1);
