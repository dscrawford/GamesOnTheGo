//! gotg-killswitch's parts. Everything that decides something -- the chord,
//! /proc, who is joining, where the bar is, what a frame draws, what danstick's
//! lines say -- is here with no SDL in it and tested on a clock the tests
//! own. The SDL, Wayland and X11 halves are `overlay`, `painter::paint` and
//! the binary's loop.

pub mod bar;
pub mod bindings;
pub mod borrowing;
pub mod chords;
pub mod clones;
pub mod configure;
pub mod consoles;
pub mod contain;
pub mod departures;
pub mod driver;
pub mod events;
pub mod forgetting;
pub mod frame;
pub mod hold;
pub mod hover;
pub mod icons;
pub mod keyboard;
pub mod killswitch;
pub mod leaders;
pub mod leaving;
pub mod listeners;
pub mod loading;
pub mod menu;
pub mod native;
pub mod ordering;
pub mod output;
pub mod overlay;
pub mod paddles;
pub mod padlink;
pub mod painter;
pub mod pairing;
pub mod placement;
pub mod pressing;
pub mod procstat;
pub mod rebind;
pub mod scene;
pub mod seating;
pub mod sending;
pub mod settings;
pub mod settings_apply;
pub mod settings_keys;
pub mod settings_menu;
pub mod settings_switch;
pub mod shapes;
pub mod stamp;
pub mod states;
pub mod steam_overlay;
pub mod steam_overlay_x11;
pub mod stream;
pub mod sway;
pub mod text;
pub mod views;

/// config/theme.yaml's colours, generated at build time.
pub mod theme {
    include!(concat!(env!("OUT_DIR"), "/theme.rs"));
}
