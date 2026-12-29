"""Property under test: the logo's runner runs, a stride repeating, its limbs
whole and its feet never through the ground, and its dust drifts back and fades."""

from __future__ import annotations

import math

import pytest

from gotg_ui import running

TIMES = [i * running.PERIOD / 16 for i in range(64)]


def close(a, b) -> bool:
    return math.dist(a, b) < 1e-6


def points(pose: running.Pose) -> list[float]:
    flat = [*pose.hip, *pose.shoulder, *pose.head, *pose.handheld, pose.handheld_angle]
    for pair in (pose.knees, pose.feet, pose.elbows, pose.hands):
        for p in pair:
            flat.extend(p)
    return flat


@pytest.mark.parametrize("t", TIMES[:16])
def test_a_stride_repeats(t):
    assert points(running.pose(t + running.PERIOD)) == pytest.approx(points(running.pose(t)), abs=1e-6)


@pytest.mark.parametrize("t", TIMES)
def test_the_thighs_are_whole_and_the_feet_stay_above_ground(t):
    pose = running.pose(t)
    for knee, foot in zip(pose.knees, pose.feet, strict=True):
        assert math.dist(pose.hip, knee) == pytest.approx(running.THIGH)
        assert foot[1] <= running.GROUND
        assert math.dist(knee, foot) <= running.SHIN + 1e-9


def test_the_legs_are_half_a_stride_apart():
    t = 0.1
    half = running.pose(t + running.PERIOD / 2)
    now = running.pose(t)
    assert close(now.knees[0], half.knees[1])
    assert close(now.knees[1], half.knees[0])


def test_it_moves():
    strides = {(running.pose(t).knees, running.pose(t).feet) for t in TIMES[:16]}
    assert len(strides) == 16


def test_every_landing_kicks_up_dust_behind_the_runner():
    t = 5 * running.PERIOD / 2
    fresh = running.dust(t)[-running.PUFFS_PER_STEP :]
    assert len(fresh) == running.PUFFS_PER_STEP
    assert all(p.alpha == 1 and p.x <= running.HIP[0] + 14 for p in fresh)


def test_one_puff_ages_the_way_it_should():
    step_every = running.PERIOD / 2
    t0 = 10 * step_every
    born = running.dust(t0)[-running.PUFFS_PER_STEP :]
    aged = running.dust(t0 + 0.3)
    # The same landing's puffs sit before any newer landing's in the list.
    newer = int(0.3 // step_every)
    end = len(aged) - newer * running.PUFFS_PER_STEP
    then = aged[end - running.PUFFS_PER_STEP : end]
    for a, b in zip(born, then, strict=True):
        assert b.x < a.x
        assert b.radius > a.radius
        assert b.alpha < a.alpha


def test_no_puff_outlives_its_life():
    assert all(p.alpha > 0 for t in TIMES for p in running.dust(t))
    t = 100.0
    assert len(running.dust(t)) <= running.PUFFS_PER_STEP * (math.ceil(running.PUFF_LIFE / (running.PERIOD / 2)) + 1)


def test_dust_is_the_same_every_time():
    assert running.dust(12.34) == running.dust(12.34)


@pytest.mark.parametrize("t", TIMES[:8])
def test_speed_lines_stay_behind_the_runner(t):
    for streak in running.streaks(t):
        assert streak.x0 < streak.x1 <= running.HIP[0] - 40
        assert 0 <= streak.alpha <= 0.55
