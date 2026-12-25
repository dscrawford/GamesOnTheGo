"""The logo's runner, in motion: where every joint is at a time, and the dust it kicks up.

Coordinates are the logo's own 256x256 box (assets/logo.svg), so a drawing
scales one number. The runner runs on the spot and the dust and speed lines
travel back past it, which reads as running without the figure leaving the
screen.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

Point = tuple[float, float]

# One stride, both legs: a quick jog, not a sprint.
PERIOD = 0.64
GROUND = 224.0
THIGH = 47.0
SHIN = 46.0
HIP = (112.0, 150.0)
# The logo's lean: the shoulder sits up and forward of the hip.
TORSO = (22.0, -68.0)
NECK = (20.0, -60.0)
HEAD_OFFSET = (38.0, -102.0)
HEAD_RADIUS = 22.0
# Each puff lives this long, drifting back at DRIFT logo units a second.
PUFF_LIFE = 0.9
DRIFT = 120.0
PUFFS_PER_STEP = 5


@dataclass(frozen=True)
class Pose:
    hip: Point
    knees: tuple[Point, Point]
    feet: tuple[Point, Point]
    shoulder: Point
    elbows: tuple[Point, Point]
    hands: tuple[Point, Point]
    head: Point
    handheld: Point
    handheld_angle: float


@dataclass(frozen=True)
class Puff:
    x: float
    y: float
    radius: float
    alpha: float


@dataclass(frozen=True)
class Streak:
    x0: float
    x1: float
    y: float
    alpha: float


def _phase(t: float) -> float:
    return 2 * math.pi * (t % PERIOD) / PERIOD


def _bob(t: float) -> float:
    # Lowest as a foot lands, twice a stride.
    return 4.0 * abs(math.cos(_phase(t)))


def _limb(start: Point, angle: float, length: float) -> Point:
    """`angle` from straight down, positive toward the front (+x)."""
    return start[0] + length * math.sin(angle), start[1] + length * math.cos(angle)


def _leg(hip: Point, phase: float) -> tuple[Point, Point]:
    swing = math.sin(phase)
    thigh = 0.35 + 0.8 * swing
    # The heel kicks up behind, tucks under on the way forward, and the shin
    # reaches out to land.
    bend = 0.2 + 1.4 * max(0.0, math.cos(phase)) ** 1.5 + 0.6 * max(0.0, -swing)
    knee = _limb(hip, thigh, THIGH)
    foot = _limb(knee, thigh - bend, SHIN)
    # The ground holds the foot up; the shin gives rather than sinking.
    return knee, (foot[0], min(foot[1], GROUND))


def pose(t: float) -> Pose:
    phase = _phase(t)
    dy = _bob(t)
    hip = (HIP[0], HIP[1] + dy)
    knees, feet = zip(_leg(hip, phase), _leg(hip, phase + math.pi), strict=True)
    shoulder = (hip[0] + TORSO[0], hip[1] + TORSO[1])
    neck = (hip[0] + NECK[0], hip[1] + NECK[1])
    # The arms hold the handheld out in front, so they sway with it a little.
    sway = 2.0 * math.sin(phase)
    elbows = ((neck[0] + 34, neck[1] + 14 + sway), (neck[0] + 18, neck[1] + 34 + sway))
    hands = ((neck[0] + 64, neck[1] + 10 + sway), (neck[0] + 44, neck[1] + 22 + sway))
    head = (hip[0] + HEAD_OFFSET[0], hip[1] + HEAD_OFFSET[1])
    handheld = (neck[0] + 72, neck[1] + 14 + sway)
    return Pose(
        hip=hip,
        knees=(knees[0], knees[1]),
        feet=(feet[0], feet[1]),
        shoulder=shoulder,
        elbows=elbows,
        hands=hands,
        head=head,
        handheld=handheld,
        handheld_angle=-12.0 + 1.5 * math.sin(phase),
    )


def _noise(step: int, k: int, salt: int) -> float:
    """A repeatable number in [0, 1) for puff `k` of step `step`."""
    n = (step * 73856093) ^ (k * 19349663) ^ (salt * 83492791)
    n = (n ^ (n >> 13)) * 1274126177 & 0xFFFFFFFF
    return (n ^ (n >> 16)) / 2**32


def dust(t: float) -> tuple[Puff, ...]:
    """The puffs in the air at `t`: each landing kicks up a few at the planted foot."""
    step_every = PERIOD / 2
    newest = math.floor(t / step_every)
    oldest = math.floor((t - PUFF_LIFE) / step_every) + 1
    puffs = []
    for step in range(max(0, oldest), newest + 1):
        age = t - step * step_every
        if not 0 <= age < PUFF_LIFE:
            continue
        life = age / PUFF_LIFE
        for k in range(PUFFS_PER_STEP):
            rise = 10 + 22 * _noise(step, k, 1)
            spread = 18 * _noise(step, k, 2)
            puffs.append(
                Puff(
                    x=HIP[0] + 14 - spread - DRIFT * age * (0.7 + 0.5 * _noise(step, k, 3)),
                    y=GROUND - 2 - rise * math.sqrt(life),
                    radius=5 + (10 + 8 * _noise(step, k, 4)) * life,
                    alpha=(1 - life) ** 1.5,
                )
            )
    return tuple(puffs)


def streaks(t: float) -> tuple[Streak, ...]:
    """The logo's three speed lines, each sliding back and fading on its own beat."""
    lines = []
    for i, (y, length) in enumerate(((96.0, 44.0), (128.0, 56.0), (160.0, 38.0))):
        travel = ((t / 0.5) + i * 0.37) % 1.0
        x1 = 62 - 30 * travel
        lines.append(Streak(x0=x1 - length, x1=x1, y=y, alpha=0.55 * (1 - travel)))
    return tuple(lines)
