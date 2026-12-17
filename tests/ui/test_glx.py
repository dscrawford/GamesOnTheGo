"""The renderer the picker asks SDL for, by video driver and what the X server offers."""

from gotg_ui.glx import renderer_options


def test_an_x_server_without_glx_gets_the_software_renderer():
    assert renderer_options("x11", False) == {"accelerated": 0}


def test_an_x_server_with_glx_is_left_to_sdl():
    assert renderer_options("x11", True) == {}


def test_an_x_server_that_could_not_be_asked_is_left_to_sdl():
    assert renderer_options("x11", None) == {}


def test_wayland_never_asks_x_anything():
    assert renderer_options("wayland", False) == {}
    assert renderer_options("wayland", None) == {}
