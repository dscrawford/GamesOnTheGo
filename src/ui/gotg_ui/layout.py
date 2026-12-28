"""Where the ten tiles go.

Geometry only, and no pygame: this is the half that can be wrong in a way a
screenshot will not show — a tile two pixels off the edge on one screen size
and not another — so it is the half worth holding in a test.
"""

from __future__ import annotations

from dataclasses import dataclass

from . import config

COLUMNS = int(config.get("theme.grid.columns", 5))
ROWS = int(config.get("theme.grid.rows", 2))
PER_PAGE = COLUMNS * ROWS

# 600x900 is what SteamGridDB calls a portrait grid, so a tile is 2:3. A tile
# of any other shape either letterboxes the art or stretches it.
TILE_ASPECT = float(config.get("theme.grid.tile_aspect", 900 / 600))

# Fractions of the shorter axis, so the grid keeps its proportions from a
# 1280x800 Deck to a 4K television without a second set of numbers.
GAP_FRACTION = float(config.get("theme.grid.gap_fraction", 0.02))
MARGIN_FRACTION = float(config.get("theme.grid.margin_fraction", 0.04))
# The band under the tiles for the selected game's details (details.py): two lines.
DETAILS_FRACTION = float(config.get("theme.grid.details_fraction", 0.08))
# The strip above the first row for the title, logo and chip.
STRIP_FRACTION = float(config.get("theme.grid.strip_fraction", 0.06))
# What the status line keeps at the very bottom, under the details.
STATUS_FRACTION = 0.04


@dataclass(frozen=True)
class Tile:
    x: int
    y: int
    width: int
    height: int

    @property
    def rect(self) -> tuple[int, int, int, int]:
        """What pygame wants."""
        return (self.x, self.y, self.width, self.height)


def details_height(height: int) -> int:
    return int(height * DETAILS_FRACTION)


def grid(width: int, height: int, reserved: int = 0, below: int | None = None) -> list[Tile]:
    """Ten tiles, in reading order, centred in the window.

    `reserved` is a band along the top that belongs to something else -- the
    strip saying who is holding which controller -- and the tiles are centred
    in what is left rather than drawn under it. In screen coordinates
    throughout, so a pointer lands on the tile it looks like it landed on.

    Reading order because the selection index and the position on the page are
    the same number — index 4 is top-right, 5 is the start of the second row —
    and anything else makes the input handler do arithmetic to find out where
    the cursor is.

    Sized to whichever axis runs out first, so a wide window gets bars at the
    sides rather than tiles cropped off the bottom.

    `below` is the band along the bottom for the details, details_height by default.
    """
    reserved = max(0, min(reserved, height - 1))
    below = details_height(height) if below is None else below
    below = max(0, min(below, height - reserved - 1))
    height = height - reserved - below
    short = max(1, min(width, height))
    gap = max(1, int(short * GAP_FRACTION))
    margin = max(1, int(short * MARGIN_FRACTION))
    strip = max(margin, int((height + reserved + below) * STRIP_FRACTION))

    usable_width = max(1, width - 2 * margin - gap * (COLUMNS - 1))
    usable_height = max(1, height - strip - margin - gap * (ROWS - 1))

    tile_width = usable_width // COLUMNS
    # The height the width implies, and the width the height implies; the
    # smaller pair is the one that fits.
    if tile_width * TILE_ASPECT * ROWS > usable_height:
        tile_height = usable_height // ROWS
        tile_width = int(tile_height / TILE_ASPECT)
    else:
        tile_height = int(tile_width * TILE_ASPECT)

    tile_width = max(1, tile_width)
    tile_height = max(1, tile_height)

    span_x = tile_width * COLUMNS + gap * (COLUMNS - 1)
    span_y = tile_height * ROWS + gap * (ROWS - 1)
    left = (width - span_x) // 2
    top = reserved + strip + max(0, (height - strip - margin - span_y) // 2)

    return [
        Tile(
            x=left + column * (tile_width + gap),
            y=top + row * (tile_height + gap),
            width=tile_width,
            height=tile_height,
        )
        for row in range(ROWS)
        for column in range(COLUMNS)
    ]


def details(width: int, height: int, reserved: int = 0) -> Tile:
    """The details band: under the last row, as wide as the grid, clear of the status line."""
    tiles = grid(width, height, reserved)
    top = tiles[-1].y + tiles[-1].height + max(1, int(height * GAP_FRACTION / 2))
    bottom = max(top + 1, height - int(height * STATUS_FRACTION))
    left = tiles[0].x
    return Tile(left, top, tiles[COLUMNS - 1].x + tiles[COLUMNS - 1].width - left, bottom - top)


def corner(width: int, height: int, text_width: int, text_height: int, pad: int = 10) -> Tile:
    """The chip at the top right: inside the margin, centred on the strip
    above the first row of tiles, with `pad` around the text. The same strip
    the hovered title is centred in, so the two share a line and the title's
    fit width is what is left."""
    tiles = grid(width, height)
    margin = int(width * MARGIN_FRACTION)
    w, h = text_width + 2 * pad, text_height + 2 * pad
    x = width - margin - w
    y = max(0, (tiles[0].y - h) // 2)
    return Tile(x, y, w, h)


def mark(width: int, height: int) -> Tile:
    """The logo at the top left: a square in the strip above the first row,
    a little shorter than the strip, lined up with the first tile."""
    first = grid(width, height)[0]
    side = max(16, first.y - 8)
    return Tile(first.x, max(0, (first.y - side) // 2), side, side)


def tile_at(x: int, y: int, width: int, height: int, reserved: int = 0) -> int | None:
    """Which tile a point is on, or None for the gaps and the margins.

    Tested against the rectangles rather than derived from the arithmetic, so
    it cannot drift out of step with grid(). The gaps answering None is the
    part that matters: a pointer resting between two tiles must not quietly
    mean the one beside it, because a click that looks like it missed would
    then launch a game.
    """
    for index, tile in enumerate(grid(width, height, reserved)):
        if tile.x <= x < tile.x + tile.width and tile.y <= y < tile.y + tile.height:
            return index
    return None


# The shelf: the other way to look at the same library. A list down the left,
# one game per row the way Steam's library reads, and the art of the one under
# the cursor filling the right.
SHELF_COLUMNS = 1
SHELF_ROWS = int(config.get("theme.shelf.rows", 12))
SHELF_PER_PAGE = SHELF_COLUMNS * SHELF_ROWS

# How much of the width the list takes. The rest is the art, which is the
# thing being looked at.
LIST_FRACTION = float(config.get("theme.shelf.list_fraction", 0.38))


def shelf(width: int, height: int, reserved: int = 0) -> tuple[Tile, list[Tile]]:
    """The art on the right, and the rows of the list on the left.

    A row is the whole width of the list column: an icon and a title, which is
    what makes it a list rather than a narrow grid. The art keeps a cover's own
    2:3 and is fitted into what is left, because stretching it is the one thing
    this view exists to avoid.
    """
    reserved = max(0, min(reserved, height - 1))
    height = height - reserved
    short = max(1, min(width, height))
    gap = max(1, int(short * GAP_FRACTION))
    margin = max(1, int(short * MARGIN_FRACTION))

    list_width = max(1, int(width * LIST_FRACTION) - margin)
    usable_height = max(1, height - 2 * margin - gap * (SHELF_ROWS - 1))
    row_height = max(1, usable_height // SHELF_ROWS)

    span_y = row_height * SHELF_ROWS + gap * (SHELF_ROWS - 1)
    top = reserved + max(margin, (height - span_y) // 2)
    rows = [
        Tile(x=margin, y=top + index * (row_height + gap), width=list_width, height=row_height)
        for index in range(SHELF_ROWS)
    ]

    # Everything to the right of the list, with the art centred in it.
    band_x = margin + list_width + margin
    band_width = max(1, width - band_x - margin)
    band_height = max(1, height - 2 * margin - details_height(height))
    art_height = band_height
    art_width = max(1, int(art_height / TILE_ASPECT))
    if art_width > band_width:
        art_width = band_width
        art_height = max(1, int(art_width * TILE_ASPECT))
    hero = Tile(
        x=band_x + (band_width - art_width) // 2,
        y=reserved + margin + (band_height - art_height) // 2,
        width=art_width,
        height=art_height,
    )
    return hero, rows


def shelf_details(width: int, height: int, reserved: int = 0) -> Tile:
    """The details band of the shelf: under the art, across the space to the right of the list."""
    hero, rows = shelf(width, height, reserved)
    margin = rows[0].x
    left = rows[0].x + rows[0].width + margin
    top = hero.y + hero.height + max(1, int(height * GAP_FRACTION / 2))
    return Tile(left, top, max(1, width - left - margin), max(1, height - margin - top))


def shelf_at(x: int, y: int, width: int, height: int, reserved: int = 0) -> int | None:
    """Which row a point is on, or None. Against the rectangles, as `tile_at`
    is, so the pointer and the drawing cannot drift apart."""
    _hero, rows = shelf(width, height, reserved)
    for index, row in enumerate(rows):
        if row.x <= x < row.x + row.width and row.y <= y < row.y + row.height:
            return index
    return None
