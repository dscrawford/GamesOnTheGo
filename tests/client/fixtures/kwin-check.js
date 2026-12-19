// After the placement script: the session's gamescope maps, asks for focus
// again, and the desk must have it every time.
const game = win("DK64 | gamescope", Number(std.getenv("KWIN_GAME_PID")));
map(game);
const seen = [workspace.activeWindow.caption];
workspace.activeWindow = game;
seen.push(workspace.activeWindow.caption);
print(`${game.output.name} fullscreen=${game.fullScreen} taskbar=${!game.skipTaskbar} active=${seen.join(",")}`);
