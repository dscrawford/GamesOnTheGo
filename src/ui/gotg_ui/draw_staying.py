"""Drawing the window a game runs under: the logo's runner, its dust, and two lines."""

from __future__ import annotations

import pygame

from . import running, theme

FIGURE = (232, 234, 240)
SHELL = (106, 168, 255)
OUTLINE = (27, 28, 32)
SCREEN = (29, 31, 36)
DUST = (214, 202, 178)
# Drawn at twice the size and scaled down: pygame's lines have no antialiasing.
SUPER = 2

_handheld: dict[int, pygame.Surface] = {}
_fonts: dict[int, pygame.font.Font] = {}


def _font(size: int) -> pygame.font.Font:
    if size not in _fonts:
        _fonts[size] = pygame.font.Font(None, size)
    return _fonts[size]


def _shell(scale: float) -> pygame.Surface:
    """The logo's handheld, unrotated, at `scale` pixels per logo unit."""
    key = round(scale * 100)
    if key not in _handheld:
        w, h = round(100 * scale), round(40 * scale)
        shell = pygame.Surface((w, h), pygame.SRCALPHA)
        pygame.draw.rect(shell, OUTLINE, shell.get_rect(), border_radius=round(18 * scale))
        inner = shell.get_rect().inflate(round(-4 * scale), round(-4 * scale))
        pygame.draw.rect(shell, SHELL, inner, border_radius=round(16 * scale))
        screen = pygame.Rect(0, 0, round(48 * scale), round(28 * scale))
        screen.center = (round(50 * scale), round(20 * scale))
        pygame.draw.rect(shell, SCREEN, screen, border_radius=round(4 * scale))
        _handheld[key] = shell
    return _handheld[key]


def _runner(t: float, side: int) -> pygame.Surface:
    big = side * SUPER
    k = big / 256
    art = pygame.Surface((big, big), pygame.SRCALPHA)

    def at(p: running.Point) -> tuple[int, int]:
        return round(p[0] * k), round(p[1] * k)

    def stroke(points: list[running.Point], width: float, colour) -> None:
        w = max(1, round(width * k))
        for a, b in zip(points, points[1:], strict=False):
            pygame.draw.line(art, colour, at(a), at(b), w)
        for p in points:
            pygame.draw.circle(art, colour, at(p), w / 2)

    for streak in running.streaks(t):
        stroke([(streak.x0, streak.y), (streak.x1, streak.y)], 10, (*FIGURE, round(255 * streak.alpha)))
    for puff in running.dust(t):
        pygame.draw.circle(art, (*DUST, round(170 * puff.alpha)), at((puff.x, puff.y)), puff.radius * k)

    pose = running.pose(t)
    for knee, foot in zip(pose.knees, pose.feet, strict=True):
        stroke([pose.hip, knee, foot], 16, FIGURE)
    stroke([pose.hip, pose.shoulder], 16, FIGURE)
    neck = (pose.hip[0] + running.NECK[0], pose.hip[1] + running.NECK[1])
    for elbow, hand in zip(pose.elbows, pose.hands, strict=True):
        stroke([neck, elbow, hand], 16, FIGURE)
    pygame.draw.circle(art, FIGURE, at(pose.head), running.HEAD_RADIUS * k)
    shell = pygame.transform.rotozoom(_shell(k), -pose.handheld_angle, 1.0)
    art.blit(shell, shell.get_rect(center=at(pose.handheld)))
    return pygame.transform.smoothscale(art, (side, side))


def draw(screen: pygame.Surface, words: tuple[str, str], t: float) -> None:
    """The runner at `t` seconds, and `words` under it."""
    screen.fill(theme.BACKGROUND)
    width, height = screen.get_size()
    side = min(width, height) * 9 // 20
    runner = _runner(t, side)
    top = height // 2 - side * 3 // 4
    screen.blit(runner, runner.get_rect(midtop=(width // 2, top)))
    below = top + side + 24
    for i, (line, size, colour) in enumerate(((words[0], 60, theme.TEXT), (words[1], 34, theme.TEXT_DIM))):
        text = _font(size).render(line, True, colour)
        screen.blit(text, text.get_rect(midtop=(width // 2, below + i * 64)))
