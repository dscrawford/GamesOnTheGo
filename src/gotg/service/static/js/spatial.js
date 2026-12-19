// Which element a direction moves to, from boxes alone ({x, y, w, h}). Pure.

const miss = (a0, a1, b0, b1) => Math.max(0, Math.max(a0, b0) - Math.min(a1, b1));

/** The index of the box nearest `from` in `dir`, or -1 when nothing lies that way.
 * Nearness is the gap along the move plus a heavier sideways miss, so the tile
 * straight below beats a closer one diagonally. */
export function nearest(from, boxes, dir) {
  const fc = { x: from.x + from.w / 2, y: from.y + from.h / 2 };
  let best = -1;
  let bestScore = Infinity;
  boxes.forEach((b, i) => {
    const bc = { x: b.x + b.w / 2, y: b.y + b.h / 2 };
    let ahead;
    let gap;
    let side;
    let size;
    if (dir === "left" || dir === "right") {
      ahead = dir === "right" ? bc.x - fc.x : fc.x - bc.x;
      gap = dir === "right" ? b.x - (from.x + from.w) : from.x - (b.x + b.w);
      side = miss(from.y, from.y + from.h, b.y, b.y + b.h);
      size = from.w;
    } else {
      ahead = dir === "down" ? bc.y - fc.y : fc.y - bc.y;
      gap = dir === "down" ? b.y - (from.y + from.h) : from.y - (b.y + b.h);
      side = miss(from.x, from.x + from.w, b.x, b.x + b.w);
      size = from.h;
    }
    // Overlapping boxes count as ahead only once they are mostly past this one.
    if (ahead <= 1 || gap < -size / 2) return;
    const score = Math.max(gap, 0) + 3 * side + 0.001 * Math.hypot(bc.x - fc.x, bc.y - fc.y);
    if (score < bestScore) {
      bestScore = score;
      best = i;
    }
  });
  return best;
}
