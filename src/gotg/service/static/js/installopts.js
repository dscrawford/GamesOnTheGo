// Pure logic, no DOM: which ways to install GOTG this browser is offered, and in what order.

export const GITHUB_INSTALL_SH = "https://raw.githubusercontent.com/dscrawford/GamesOnTheGo/master/install.sh";

// The same function as install_page.INSTALL_LINE_JS (tests/web/test_install_options.py holds them together).
export function installLine(installSh, claim, machine) {
  let line = "curl --proto '=https' --tlsv1.2 -fsSL " + installSh + " | bash";
  if (claim) line += " -s -- --claim " + claim;
  if (claim && machine) line += " --machine " + machine;
  return line;
}

// What install.sh supports, in the words docs/install.md uses.
export const SYSTEMS = [
  "SteamOS (Steam Deck)",
  "Bazzite, Fedora Silverblue / Kinoite and other Fedora Atomic",
  "Fedora Workstation",
  "Debian, Ubuntu and their derivatives",
  "Arch Linux",
];

/** "phone" (Android, iOS, iPadOS), "linux" (a desktop, a Deck), or "other" (Windows, macOS, ChromeOS). */
export function deviceKind(ua, touchPoints = 0) {
  if (/Android|iPhone|iPod/i.test(ua)) return "phone";
  // iPadOS asks for the desktop site and says Macintosh; only its touch points tell.
  if (/iPad/i.test(ua) || (/Macintosh/i.test(ua) && touchPoints > 1)) return "phone";
  if (/CrOS/i.test(ua)) return "other";
  if (/Linux|X11/i.test(ua)) return "linux";
  return "other";
}

/** How the web app installs here: "installed", "prompt" (Chrome's own dialog), "ios" (Share sheet), or "menu". */
export function appWay({ standalone, canPrompt, ua }) {
  if (standalone) return "installed";
  if (canPrompt) return "prompt";
  if (/iPhone|iPad|iPod|Macintosh/i.test(ua) && !/CriOS|FxiOS|Android/i.test(ua)) return "ios";
  return "menu";
}

/** The sections of the install page, the one this device most likely wants first. */
export function sections(kind) {
  return kind === "phone" ? ["app", "linux"] : kind === "linux" ? ["linux", "app"] : ["app", "linux"];
}
