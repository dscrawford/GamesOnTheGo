//! The menu's Stream section: the client's stream directory (stream.json,
//! stats.json, apply.json; docs/stream-settings.md), the choices, and auto-balance.

use std::fs;
use std::path::{Path, PathBuf};

use serde_json::Value;

use crate::settings::{Apply, Choice as SettingChoice, Read, Row, StreamField};

/// The presets, in the menu's order: the first three step down to the next.
pub const PRESETS: [Preset; 4] = [Preset::Low, Preset::Balanced, Preset::Sharp, Preset::Auto];
/// fps choices; 0 is the preset's own (the client's default).
pub const FPS: [u32; 5] = [0, 30, 60, 90, 120];
/// Bitrate caps in kbps; 0 is the preset's own.
pub const BITRATES: [u32; 6] = [0, 5_000, 10_000, 20_000, 40_000, 80_000];

/// Loss above this, or latency `LATENCY_MS` over the stream's own floor, held
/// `BAD_SECONDS`: the stream struggles. The floor, not a fixed line: a WAN
/// round trip (a tailnet's ~90 ms) is not fixed by a smaller picture.
pub const LOSS_PCT: f64 = 5.0;
pub const LATENCY_MS: u32 = 40;
pub const BAD_SECONDS: f64 = 10.0;
/// This many IDR requests (each a frame lost) within `IDR_WINDOW` struggles too.
pub const IDR_BURST: u32 = 3;
pub const IDR_WINDOW: f64 = 30.0;
/// After a (re)connect the first seconds are not judged: decoders warm up.
pub const SETTLE_SECONDS: f64 = 60.0;
/// A suggestion is not repeated for this long.
pub const SUGGEST_AGAIN: f64 = 300.0;
/// Auto steps back up after this long clean, doubled each time it had to step down.
pub const GOOD_SECONDS: f64 = 300.0;
pub const GOOD_SECONDS_MAX: f64 = 2400.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Preset {
    Low,
    Balanced,
    Sharp,
    Auto,
}

impl Preset {
    pub fn key(self) -> &'static str {
        match self {
            Self::Low => "low",
            Self::Balanced => "balanced",
            Self::Sharp => "sharp",
            Self::Auto => "auto",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Low => "Low latency",
            Self::Balanced => "Balanced",
            Self::Sharp => "Sharp",
            Self::Auto => "Auto",
        }
    }

    pub fn from_key(key: &str) -> Option<Self> {
        PRESETS.into_iter().find(|p| p.key() == key)
    }

    pub fn index(self) -> usize {
        PRESETS.iter().position(|&p| p == self).unwrap_or(3)
    }
}

/// A stream's mode: width and height.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Mode {
    pub width: u32,
    pub height: u32,
}

impl Mode {
    pub fn parse(text: &str) -> Option<Self> {
        let (w, h) = text.split_once('x')?;
        Some(Self {
            width: w.parse().ok().filter(|&w| w > 0)?,
            height: h.parse().ok().filter(|&h| h > 0)?,
        })
    }

    pub fn text(self) -> String {
        format!("{}x{}", self.width, self.height)
    }
}

/// `stream.json`: the stream this machine is playing.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Live {
    pub pid: i32,
    pub host: String,
    /// `handheld` or `docked`: the choice is kept per display.
    pub display: String,
    /// The preset in effect; None when the stream was started at a set size.
    pub preset: Option<Preset>,
    pub mode: Option<Mode>,
    pub fps: u32,
    pub bitrate: u32,
    /// The size the host's game was started at: a resume cannot go sharper.
    pub launched: Option<Mode>,
    pub reconnecting: bool,
    /// An automatic step is in effect: Auto still steers, whatever `preset` says.
    pub auto: bool,
    /// What was picked for fps and bitrate: 0 for the preset's own.
    pub pick_fps: u32,
    pub pick_bitrate: u32,
    /// Each preset's mode and bitrate here, in `PRESETS` order.
    pub presets: [(Option<Mode>, u32); 4],
}

impl Live {
    pub fn parse(text: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(text).ok()?;
        let pid = i32::try_from(v.get("pid")?.as_i64()?).ok().filter(|&p| p > 1)?;
        let s = |key: &str| v.get(key).and_then(Value::as_str).unwrap_or("");
        let n = |key: &str| {
            v.get(key)
                .and_then(Value::as_u64)
                .map_or(0, |n| n.min(u64::from(u32::MAX)) as u32)
        };
        let presets = PRESETS.map(|p| {
            let one = v.get("presets").and_then(|all| all.get(p.key()));
            let mode = one
                .and_then(|o| o.get("resolution"))
                .and_then(Value::as_str)
                .and_then(Mode::parse);
            let rate = one
                .and_then(|o| o.get("bitrate"))
                .and_then(Value::as_u64)
                .unwrap_or(0);
            (mode, rate.min(u64::from(u32::MAX)) as u32)
        });
        Some(Self {
            pid,
            host: printable(s("host")),
            display: printable(s("display")),
            preset: Preset::from_key(s("preset")),
            mode: Mode::parse(s("resolution")),
            fps: n("fps"),
            bitrate: n("bitrate"),
            launched: Mode::parse(s("launched")),
            reconnecting: v.get("reconnecting").and_then(Value::as_bool).unwrap_or(false),
            auto: v.get("auto").and_then(Value::as_bool).unwrap_or(false),
            pick_fps: n("pick_fps"),
            pick_bitrate: n("pick_bitrate"),
            presets,
        })
    }

    /// Whether a pick of `preset` would be sharper than the host's game was
    /// started at: true only from the next stream on.
    /// Whether auto-balance applies its steps rather than suggesting them.
    pub fn steered(&self) -> bool {
        self.auto || self.preset == Some(Preset::Auto)
    }

    pub fn sharper_later(&self, preset: Preset) -> bool {
        match (self.presets[preset.index()].0, self.launched) {
            (Some(mode), Some(launched)) => mode.height > launched.height,
            _ => false,
        }
    }
}

/// `stats.json`: what Moonlight's log says the stream is now.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Stats {
    pub mode: Option<Mode>,
    pub fps: u32,
    pub bitrate: u32,
    pub codec: String,
    pub latency_ms: Option<u32>,
    pub loss_pct: Option<f64>,
    pub idr_requests: u32,
}

impl Stats {
    pub fn parse(text: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(text).ok()?;
        let n = |key: &str| {
            v.get(key)
                .and_then(Value::as_u64)
                .map(|n| n.min(u64::from(u32::MAX)) as u32)
        };
        Some(Self {
            mode: v.get("resolution").and_then(Value::as_str).and_then(Mode::parse),
            fps: n("fps").unwrap_or(0),
            bitrate: n("bitrate").unwrap_or(0),
            codec: printable(v.get("codec").and_then(Value::as_str).unwrap_or("")),
            latency_ms: n("latency_ms"),
            loss_pct: v
                .get("loss_pct")
                .and_then(Value::as_f64)
                .filter(|l| l.is_finite() && *l >= 0.0),
            idr_requests: n("idr_requests").unwrap_or(0),
        })
    }

    /// One line for the menu: what is in effect now.
    pub fn line(&self) -> String {
        let mut parts = Vec::new();
        if let Some(mode) = self.mode {
            parts.push(format!("{} @ {} fps", mode.text(), self.fps));
        }
        if self.bitrate > 0 {
            parts.push(mbps(self.bitrate));
        }
        if !self.codec.is_empty() {
            parts.push(self.codec.clone());
        }
        if let Some(latency) = self.latency_ms {
            parts.push(format!("{latency} ms"));
        }
        if let Some(loss) = self.loss_pct {
            parts.push(format!("{loss:.1}% loss"));
        }
        if parts.is_empty() {
            "Connecting…".to_owned()
        } else {
            parts.join("  ·  ")
        }
    }
}

pub fn mbps(kbps: u32) -> String {
    if kbps.is_multiple_of(1000) {
        format!("{} Mbps", kbps / 1000)
    } else {
        format!("{:.1} Mbps", f64::from(kbps) / 1000.0)
    }
}

fn printable(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).take(40).collect()
}

/// The fps choices a display of `refresh` Hz can show; with no refresh known, all.
pub fn fps_choices(refresh: Option<u32>) -> Vec<u32> {
    FPS.into_iter()
        .filter(|&f| f == 0 || refresh.is_none_or(|r| f <= r + 1))
        .collect()
}

/// A pick: a preset, and fps and bitrate (0 for the preset's own).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Choice {
    pub preset: Preset,
    pub fps: u32,
    pub bitrate: u32,
}

impl Choice {
    /// `apply.json`. `save` false: an automatic step, not kept as this display's choice.
    pub fn json(self, save: bool) -> String {
        serde_json::json!({
            "preset": self.preset.key(),
            "fps": self.fps,
            "bitrate": self.bitrate,
            "save": save,
        })
        .to_string()
    }
}

impl Choice {
    /// `apply.json` read back: a pick handed over and not yet taken.
    pub fn parse(text: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(text).ok()?;
        let n = |key: &str| {
            v.get(key)
                .and_then(Value::as_u64)
                .and_then(|n| u32::try_from(n).ok())
        };
        Some(Self {
            preset: Preset::from_key(v.get("preset")?.as_str()?)?,
            fps: n("fps").unwrap_or(0),
            bitrate: n("bitrate").unwrap_or(0),
        })
    }

    /// The pick in effect in `live`.
    pub fn of(live: &Live) -> Self {
        Self {
            preset: live.preset.unwrap_or(Preset::Auto),
            fps: live.pick_fps,
            bitrate: live.pick_bitrate,
        }
    }

    /// This pick with one Stream row's choice changed.
    pub fn with(self, field: StreamField, value: &str) -> Result<Self, String> {
        let number = || {
            value
                .parse::<u32>()
                .map_err(|_| format!("{value} is not a number"))
        };
        Ok(match field {
            StreamField::Preset => Self {
                preset: Preset::from_key(value).ok_or_else(|| format!("no preset {value}"))?,
                ..self
            },
            StreamField::Fps => Self {
                fps: number()?,
                ..self
            },
            StreamField::Bitrate => Self {
                bitrate: number()?,
                ..self
            },
        })
    }

    /// This pick's value for a Stream row.
    pub fn value(self, field: StreamField) -> String {
        match field {
            StreamField::Preset => self.preset.key().to_owned(),
            StreamField::Fps => self.fps.to_string(),
            StreamField::Bitrate => self.bitrate.to_string(),
        }
    }
}

pub const PRESET_ID: &str = "stream.preset";
pub const FPS_ID: &str = "stream.fps";
pub const BITRATE_ID: &str = "stream.bitrate";

/// The Stream section's rows for `live`, after the table's own: the
/// presets at their sizes here, the fps `fps` offers, and the bitrate caps.
/// The painter builds the same from the same files, so the rows' places and
/// choices match the killswitch's; only the words follow `live`.
pub fn rows(live: &Live, fps: &[u32]) -> Vec<Row> {
    let preset_label = |p: Preset| match live.presets[p.index()] {
        (Some(mode), _) if p != Preset::Auto => format!("{} ({})", p.label(), mode.text()),
        _ => p.label().to_owned(),
    };
    let row = |id: &str, label: &str, field, choices: Vec<SettingChoice>, default: &str| {
        let values = choices.iter().map(|c| c.value.clone()).collect();
        Row {
            id: id.to_owned(),
            section: "Stream".to_owned(),
            label: label.to_owned(),
            default: default.to_owned(),
            choices,
            apply: Apply::Stream(field),
            read: Read::Stream { field, values },
        }
    };
    let choice = |value: String, label: String| SettingChoice { value, label };
    vec![
        row(
            PRESET_ID,
            "Preset",
            StreamField::Preset,
            PRESETS
                .iter()
                .map(|&p| choice(p.key().to_owned(), preset_label(p)))
                .collect(),
            Preset::Auto.key(),
        ),
        row(
            FPS_ID,
            "Frame rate",
            StreamField::Fps,
            fps.iter()
                .map(|&f| {
                    let label = if f == 0 {
                        "The preset's".to_owned()
                    } else {
                        format!("{f} fps")
                    };
                    choice(f.to_string(), label)
                })
                .collect(),
            "0",
        ),
        row(
            BITRATE_ID,
            "Bitrate",
            StreamField::Bitrate,
            BITRATES
                .iter()
                .map(|&b| {
                    let label = if b == 0 {
                        "The preset's".to_owned()
                    } else {
                        format!("at most {}", mbps(b))
                    };
                    choice(b.to_string(), label)
                })
                .collect(),
            "0",
        ),
    ]
}

/// The value of `field` in effect, by what Moonlight says the stream is
/// (`stats`) against what the client asked it for (`live`): None while it
/// reconnects, or when Moonlight streams something else.
pub fn read_back(live: &Live, stats: &Stats, field: StreamField) -> Option<String> {
    if live.reconnecting {
        return None;
    }
    let mode = stats.mode?;
    let pick = Choice::of(live);
    let holds = match field {
        StreamField::Preset => {
            live.presets[pick.preset.index()].0 == Some(mode)
                || (pick.preset == Preset::Auto && live.mode == Some(mode))
        }
        StreamField::Fps => stats.fps == live.fps && (pick.fps == 0 || pick.fps == live.fps),
        // With no cap Moonlight picks its own, which any rate it says is.
        StreamField::Bitrate => {
            stats.bitrate > 0
                && (live.bitrate == 0 || stats.bitrate == live.bitrate)
                && (pick.bitrate == 0 || pick.bitrate == live.bitrate)
        }
    };
    holds.then(|| pick.value(field))
}

/// The client's stream directory, while a stream runs.
#[derive(Debug, Clone)]
pub struct Dir {
    path: PathBuf,
}

impl Dir {
    /// `$XDG_RUNTIME_DIR/gotg/stream`, as `stream_live_dir` names it.
    pub fn from_env() -> Option<Self> {
        let runtime = std::env::var_os("XDG_RUNTIME_DIR")?;
        Some(Self::at(&Path::new(&runtime).join("gotg/stream")))
    }

    pub fn at(path: &Path) -> Self {
        Self {
            path: path.to_owned(),
        }
    }

    /// The stream, while its client is alive.
    pub fn live(&self) -> Option<Live> {
        let live = Live::parse(&fs::read_to_string(self.path.join("stream.json")).ok()?)?;
        // SAFETY: signal 0 only asks whether the process is there.
        (unsafe { libc::kill(live.pid, 0) } == 0).then_some(live)
    }

    pub fn stats(&self) -> Option<Stats> {
        Stats::parse(&fs::read_to_string(self.path.join("stats.json")).ok()?)
    }

    /// When stats.json last changed, for a frame to differ when its words do.
    pub fn stamp(&self) -> u32 {
        let modified = |name: &str| {
            fs::metadata(self.path.join(name))
                .and_then(|m| m.modified())
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map_or(0, |d| d.as_millis() as u32)
        };
        modified("stats.json") ^ modified("stream.json").rotate_left(16)
    }

    /// A pick handed over that the client has not taken yet.
    pub fn pending(&self) -> Option<Choice> {
        Choice::parse(&fs::read_to_string(self.path.join("apply.json")).ok()?)
    }

    /// Hand the client a pick: written whole, then put in place.
    pub fn apply(&self, choice: Choice, save: bool) -> std::io::Result<()> {
        let part = self.path.join("apply.json.part");
        fs::write(&part, choice.json(save))?;
        fs::rename(part, self.path.join("apply.json"))
    }
}

/// The highest refresh an EDID allows: its range limits, else its first
/// detailed timing.
pub fn edid_refresh(edid: &[u8]) -> Option<u32> {
    if edid.len() < 128 || edid[..8] != [0, 255, 255, 255, 255, 255, 255, 0] {
        return None;
    }
    let descriptors = || (0..4).map(|i| &edid[54 + 18 * i..72 + 18 * i]);
    let limits = descriptors()
        .find(|d| d[..3] == [0, 0, 0] && d[3] == 0xfd)
        .map(|d| {
            // Byte 4 bit 1: the maximum vertical rate is offset by 255.
            u32::from(d[6]) + if d[4] & 0x02 != 0 { 255 } else { 0 }
        });
    limits.or_else(|| {
        let d = descriptors().find(|d| d[0] != 0 || d[1] != 0)?;
        let clock = u64::from(u16::from_le_bytes([d[0], d[1]])) * 10_000;
        let h = u64::from(d[2]) | u64::from(d[4] & 0xf0) << 4;
        let hb = u64::from(d[3]) | u64::from(d[4] & 0x0f) << 8;
        let v = u64::from(d[5]) | u64::from(d[7] & 0xf0) << 4;
        let vb = u64::from(d[6]) | u64::from(d[7] & 0x0f) << 8;
        let total = (h + hb) * (v + vb);
        (total > 0).then(|| ((clock + total / 2) / total) as u32)
    })
}

/// The refresh of the display the stream is on: an external one when
/// connected, else the panel (as `stream_screen` picks).
pub fn display_refresh(sys: &Path) -> Option<u32> {
    let mut external = None;
    let mut panel = None;
    let mut connectors: Vec<PathBuf> = fs::read_dir(sys.join("class/drm"))
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .collect();
    connectors.sort();
    for dir in connectors {
        let name = dir.file_name().and_then(|n| n.to_str()).unwrap_or("").to_owned();
        if !name.contains('-')
            || fs::read_to_string(dir.join("status"))
                .map(|s| s.trim() != "connected")
                .unwrap_or(true)
        {
            continue;
        }
        let Some(refresh) = fs::read(dir.join("edid")).ok().and_then(|e| edid_refresh(&e)) else {
            continue;
        };
        let builtin = ["-eDP-", "-LVDS-", "-DSI-"].iter().any(|k| name.contains(k));
        let slot = if builtin { &mut panel } else { &mut external };
        slot.get_or_insert(refresh);
    }
    external.or(panel)
}

/// What auto-balance makes of the stream.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Advice {
    /// Pick this lower preset (a preset chosen by hand).
    Suggest(Preset),
    /// Apply it now (Auto).
    Step(Preset),
    /// Apply this higher one now: Auto, clean long enough after a step down.
    Raise(Preset),
}

/// One step back up for a stream Auto stepped down: the next preset taller
/// than what it streams, up to Auto's own size and what the game was started
/// at (a resume cannot go sharper). At Auto's size it is Auto again.
pub fn higher(live: &Live) -> Option<Preset> {
    if !live.auto {
        return None;
    }
    let height = live.mode?.height;
    let auto = live.presets[Preset::Auto.index()].0?.height;
    let cap = live.launched.map_or(auto, |l| l.height.min(auto));
    let next = [Preset::Low, Preset::Balanced, Preset::Sharp]
        .into_iter()
        .find(|p| live.presets[p.index()].0.is_some_and(|m| m.height > height))?;
    let next_height = live.presets[next.index()].0?.height;
    if next_height >= auto && auto > height && auto <= cap {
        Some(Preset::Auto)
    } else {
        (next_height <= cap).then_some(next)
    }
}

/// The preset under `live`'s: Sharp to Balanced to Low. Auto steps to the
/// first preset smaller than what it streams; Low is the floor.
pub fn lower(live: &Live) -> Option<Preset> {
    match live.preset? {
        Preset::Sharp => Some(Preset::Balanced),
        Preset::Balanced => Some(Preset::Low),
        Preset::Low => None,
        Preset::Auto => {
            let height = live.mode?.height;
            [Preset::Balanced, Preset::Low]
                .into_iter()
                .find(|p| live.presets[p.index()].0.is_some_and(|m| m.height < height))
        }
    }
}

/// Watches the stats and says when the stream has struggled long enough,
/// and, for Auto, when it has been clean long enough to go back up.
#[derive(Debug, Clone, Default)]
pub struct Balancer {
    /// The mode it last judged, and since when: a reconnect starts over.
    connected: Option<(Option<Mode>, f64)>,
    bad_since: Option<f64>,
    good_since: Option<f64>,
    /// IDR request counts seen, with when.
    idr: Vec<(f64, u32)>,
    said_at: Option<f64>,
    /// Kept over reconnects: the lowest round trip seen, and how long Auto
    /// waits clean before stepping up (0 for `GOOD_SECONDS`).
    floor_ms: Option<u32>,
    good_wait: f64,
}

impl Balancer {
    pub fn feed(&mut self, live: &Live, stats: &Stats, now: f64) -> Option<Advice> {
        if live.reconnecting {
            self.connected = None;
            return None;
        }
        match self.connected {
            Some((mode, _)) if mode == stats.mode => {}
            _ => {
                *self = Self {
                    connected: Some((stats.mode, now)),
                    said_at: self.said_at,
                    floor_ms: self.floor_ms,
                    good_wait: self.good_wait,
                    ..Self::default()
                };
            }
        }
        let since = self.connected.map_or(now, |(_, at)| at);
        self.idr.retain(|&(at, _)| now - at <= IDR_WINDOW);
        self.idr.push((now, stats.idr_requests));
        if let Some(latency) = stats.latency_ms {
            self.floor_ms = Some(self.floor_ms.map_or(latency, |f| f.min(latency)));
        }
        if now - since < SETTLE_SECONDS {
            self.bad_since = None;
            self.good_since = None;
            return None;
        }
        let floor = self.floor_ms.unwrap_or(0);
        let bad = stats.loss_pct.is_some_and(|l| l > LOSS_PCT)
            || stats
                .latency_ms
                .is_some_and(|l| l > floor.saturating_add(LATENCY_MS));
        if !bad {
            self.bad_since = None;
        } else if self.bad_since.is_none() {
            self.bad_since = Some(now);
        }
        let held_bad = self.bad_since.is_some_and(|at| now - at >= BAD_SECONDS);
        let first = self.idr.first().map_or(stats.idr_requests, |&(_, n)| n);
        let burst = stats.idr_requests.saturating_sub(first) >= IDR_BURST;
        if held_bad || burst {
            self.good_since = None;
        } else {
            if bad {
                self.good_since = None;
            } else if self.good_since.is_none() {
                self.good_since = Some(now);
            }
            let wait = if self.good_wait > 0.0 {
                self.good_wait
            } else {
                GOOD_SECONDS
            };
            if !self.good_since.is_some_and(|at| now - at >= wait) {
                return None;
            }
            let up = higher(live)?;
            self.good_since = None;
            self.idr.clear();
            return Some(Advice::Raise(up));
        }
        let auto = live.steered();
        if !auto && self.said_at.is_some_and(|at| now - at < SUGGEST_AGAIN) {
            return None;
        }
        let to = lower(live)?;
        self.said_at = Some(now);
        self.bad_since = None;
        self.idr.clear();
        if auto {
            // Stepping down again after a step up: wait longer before the next.
            self.good_wait = (if self.good_wait > 0.0 {
                self.good_wait * 2.0
            } else {
                GOOD_SECONDS
            })
            .min(GOOD_SECONDS_MAX);
        }
        Some(if auto {
            Advice::Step(to)
        } else {
            Advice::Suggest(to)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn live(preset: Preset, mode: &str) -> Live {
        Live::parse(&format!(
            r#"{{"pid": 4242, "host": "desk", "display": "docked", "native": "3840x2160", "preset": "{}",
               "resolution": "{mode}", "fps": 60, "bitrate": 20000, "launched": "1920x1080", "reconnecting": false,
               "presets": {{"low": {{"resolution": "1280x720", "bitrate": 10000}},
                            "balanced": {{"resolution": "1920x1080", "bitrate": 20000}},
                            "sharp": {{"resolution": "2560x1440", "bitrate": 40000}},
                            "auto": {{"resolution": "1920x1080", "bitrate": 0}}}}}}"#,
            preset.key()
        ))
        .expect("present")
    }

    fn stats(mode: &str, latency: u32, loss: f64, idr: u32) -> Stats {
        Stats {
            mode: Mode::parse(mode),
            fps: 60,
            bitrate: 20000,
            codec: "HEVC".into(),
            latency_ms: Some(latency),
            loss_pct: Some(loss),
            idr_requests: idr,
        }
    }

    #[test]
    fn the_clients_stream_json_is_read_as_it_writes_it() {
        let l = live(Preset::Balanced, "1920x1080");
        assert_eq!(
            (l.pid, l.host.as_str(), l.display.as_str()),
            (4242, "desk", "docked")
        );
        assert_eq!(l.preset, Some(Preset::Balanced));
        assert_eq!(l.mode, Mode::parse("1920x1080"));
        assert_eq!(l.presets[0], (Mode::parse("1280x720"), 10000));
        assert_eq!(l.presets[3], (Mode::parse("1920x1080"), 0));
        assert!(Live::parse(r#"{"pid": 1}"#).is_none(), "pid 1 is never a client");
        assert!(Live::parse("not json").is_none());
        let started_at_a_size = Live::parse(r#"{"pid": 9, "preset": ""}"#).expect("present");
        assert_eq!(started_at_a_size.preset, None);
    }

    #[test]
    fn the_stats_line_says_what_is_known_and_waits_for_the_rest() {
        let s = Stats::parse(
            r#"{"resolution": "1920x1080", "fps": 60, "bitrate": 20000, "codec": "HEVC", "latency_ms": 12, "loss_pct": 0.5, "idr_requests": 1}"#,
        )
        .expect("present");
        assert_eq!(
            s.line(),
            "1920x1080 @ 60 fps  ·  20 Mbps  ·  HEVC  ·  12 ms  ·  0.5% loss"
        );
        let early = Stats::parse(
            r#"{"resolution": "", "fps": 0, "bitrate": 0, "codec": "", "latency_ms": null, "loss_pct": null, "idr_requests": 0}"#,
        )
        .expect("present");
        assert_eq!(early.line(), "Connecting…");
        assert_eq!(mbps(7500), "7.5 Mbps");
    }

    #[test]
    fn fps_stops_at_what_the_display_shows() {
        assert_eq!(fps_choices(Some(60)), vec![0, 30, 60]);
        assert_eq!(fps_choices(Some(90)), vec![0, 30, 60, 90]);
        assert_eq!(fps_choices(Some(59)), vec![0, 30, 60], "59.94 Hz reads as 59");
        assert_eq!(fps_choices(Some(144)), FPS.to_vec());
        assert_eq!(fps_choices(None), FPS.to_vec());
    }

    #[test]
    fn a_pick_is_written_for_the_client() {
        let choice = Choice {
            preset: Preset::Low,
            fps: 30,
            bitrate: 0,
        };
        let v: Value = serde_json::from_str(&choice.json(true)).expect("present");
        assert_eq!(
            v,
            serde_json::json!({"preset": "low", "fps": 30, "bitrate": 0, "save": true})
        );
        let dir = std::env::temp_dir().join(format!("gotg-stream-test-{}", std::process::id()));
        fs::create_dir_all(&dir).expect("present");
        Dir::at(&dir).apply(choice, false).expect("present");
        let written: Value =
            serde_json::from_str(&fs::read_to_string(dir.join("apply.json")).expect("present"))
                .expect("present");
        assert_eq!(written["save"], false);
        assert!(!dir.join("apply.json.part").exists());
        fs::remove_dir_all(dir).expect("present");
    }

    #[test]
    fn a_stream_whose_client_is_gone_is_no_stream() {
        let dir = std::env::temp_dir().join(format!("gotg-stream-live-{}", std::process::id()));
        fs::create_dir_all(&dir).expect("present");
        let me = std::process::id();
        fs::write(
            dir.join("stream.json"),
            format!(r#"{{"pid": {me}, "preset": "auto"}}"#),
        )
        .expect("present");
        assert!(Dir::at(&dir).live().is_some());
        fs::write(
            dir.join("stream.json"),
            r#"{"pid": 2147483646, "preset": "auto"}"#,
        )
        .expect("present");
        assert!(Dir::at(&dir).live().is_none());
        fs::remove_dir_all(dir).expect("present");
    }

    #[test]
    fn going_sharper_than_the_game_was_started_waits_for_the_next_stream() {
        let l = live(Preset::Balanced, "1920x1080");
        assert!(l.sharper_later(Preset::Sharp));
        assert!(!l.sharper_later(Preset::Low));
        assert!(!l.sharper_later(Preset::Balanced));
    }

    fn edid_with(descriptor: [u8; 18]) -> Vec<u8> {
        let mut e = vec![0u8; 128];
        e[..8].copy_from_slice(&[0, 255, 255, 255, 255, 255, 255, 0]);
        e[54..72].copy_from_slice(&descriptor);
        e
    }

    #[test]
    fn the_refresh_comes_from_the_edids_range_limits_else_its_timing() {
        let mut limits = [0u8; 18];
        limits[3] = 0xfd;
        limits[5] = 48;
        limits[6] = 120;
        assert_eq!(edid_refresh(&edid_with(limits)), Some(120));
        limits[4] = 0x02;
        limits[6] = 5;
        assert_eq!(edid_refresh(&edid_with(limits)), Some(260));
        // 1920x1080@60: 148.5 MHz, 2200 x 1125 total.
        let mut timing = [0u8; 18];
        timing[..2].copy_from_slice(&14850u16.to_le_bytes());
        timing[2] = (1920 & 0xff) as u8;
        timing[3] = (280 & 0xff) as u8;
        timing[4] = ((1920 >> 8) << 4 | (280 >> 8)) as u8;
        timing[5] = (1080 & 0xff) as u8;
        timing[6] = 45;
        timing[7] = ((1080 >> 8) << 4) as u8;
        assert_eq!(edid_refresh(&edid_with(timing)), Some(60));
        assert_eq!(edid_refresh(&[0; 10]), None);
    }

    #[test]
    fn the_display_is_the_external_one_when_connected() {
        let sys = std::env::temp_dir().join(format!("gotg-stream-sys-{}", std::process::id()));
        let connector = |name: &str, status: &str, hz: u8| {
            let dir = sys.join("class/drm").join(name);
            fs::create_dir_all(&dir).expect("present");
            fs::write(dir.join("status"), status).expect("present");
            let mut limits = [0u8; 18];
            limits[3] = 0xfd;
            limits[6] = hz;
            fs::write(dir.join("edid"), edid_with(limits)).expect("present");
        };
        connector("card0-eDP-1", "connected\n", 90);
        connector("card0-DP-1", "disconnected\n", 120);
        assert_eq!(display_refresh(&sys), Some(90));
        connector("card0-DP-1", "connected\n", 120);
        assert_eq!(display_refresh(&sys), Some(120));
        fs::remove_dir_all(sys).expect("present");
    }

    #[test]
    fn each_preset_steps_down_to_the_next_and_auto_to_one_smaller_than_it_streams() {
        assert_eq!(lower(&live(Preset::Sharp, "2560x1440")), Some(Preset::Balanced));
        assert_eq!(lower(&live(Preset::Balanced, "1920x1080")), Some(Preset::Low));
        assert_eq!(lower(&live(Preset::Low, "1280x720")), None);
        assert_eq!(lower(&live(Preset::Auto, "1920x1080")), Some(Preset::Low));
        assert_eq!(lower(&live(Preset::Auto, "2560x1440")), Some(Preset::Balanced));
    }

    #[test]
    fn a_stream_that_struggles_for_ten_seconds_is_stepped_down_once_settled() {
        let l = live(Preset::Auto, "1920x1080");
        let mut b = Balancer::default();
        let t0 = 10_000.0;
        // Bad from the start, but the first minute is not judged.
        for s in 0..60 {
            assert_eq!(
                b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + f64::from(s)),
                None
            );
        }
        assert_eq!(b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + 65.0), None);
        assert_eq!(
            b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + 70.0),
            None,
            "five seconds bad"
        );
        assert_eq!(
            b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + 75.0),
            Some(Advice::Step(Preset::Low))
        );
    }

    #[test]
    fn a_brief_spike_is_not_struggling() {
        let l = live(Preset::Balanced, "1920x1080");
        let mut b = Balancer::default();
        let t0 = 10_000.0;
        b.feed(&l, &stats("1920x1080", 10, 0.0, 0), t0);
        for s in [61.0, 65.0] {
            assert_eq!(b.feed(&l, &stats("1920x1080", 90, 0.0, 0), t0 + s), None);
        }
        assert_eq!(b.feed(&l, &stats("1920x1080", 10, 0.0, 0), t0 + 69.0), None);
        assert_eq!(b.feed(&l, &stats("1920x1080", 90, 0.0, 0), t0 + 75.0), None);
    }

    #[test]
    fn lost_frames_in_a_burst_are_struggling_and_a_hand_picked_preset_is_only_suggested_once() {
        let l = live(Preset::Sharp, "2560x1440");
        let mut b = Balancer::default();
        let t0 = 10_000.0;
        b.feed(&l, &stats("2560x1440", 10, 0.0, 0), t0);
        assert_eq!(b.feed(&l, &stats("2560x1440", 10, 0.0, 1), t0 + 61.0), None);
        assert_eq!(
            b.feed(&l, &stats("2560x1440", 10, 0.0, 4), t0 + 70.0),
            Some(Advice::Suggest(Preset::Balanced))
        );
        assert_eq!(
            b.feed(&l, &stats("2560x1440", 10, 0.0, 9), t0 + 80.0),
            None,
            "not again within five minutes"
        );
    }

    #[test]
    fn a_reconnect_starts_the_judging_over() {
        let mut l = live(Preset::Auto, "1920x1080");
        let mut b = Balancer::default();
        let t0 = 10_000.0;
        b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0);
        b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + 61.0);
        l.reconnecting = true;
        assert_eq!(b.feed(&l, &stats("1920x1080", 80, 9.0, 0), t0 + 72.0), None);
        l.reconnecting = false;
        l.mode = Mode::parse("1280x720");
        assert_eq!(b.feed(&l, &stats("1280x720", 80, 9.0, 0), t0 + 80.0), None);
        assert_eq!(
            b.feed(&l, &stats("1280x720", 80, 9.0, 0), t0 + 95.0),
            None,
            "settling again"
        );
    }

    /// What the client writes after Auto stepped down: the step's preset, still Auto's.
    fn stepped(preset: Preset, mode: &str, auto_mode: &str, launched: &str) -> Live {
        let mut l = live(preset, mode);
        l.auto = true;
        l.presets[Preset::Auto.index()].0 = Mode::parse(auto_mode);
        l.launched = Mode::parse(launched);
        l
    }

    /// Feeds `stats` once a second from `from` to `to`; the first advice, with when.
    fn run(b: &mut Balancer, l: &Live, s: &Stats, from: u32, to: u32) -> Option<(Advice, u32)> {
        (from..=to).find_map(|t| b.feed(l, s, 10_000.0 + f64::from(t)).map(|a| (a, t)))
    }

    #[test]
    fn a_long_round_trip_alone_is_not_struggling() {
        // The owner's tailnet: ~90 ms, steady. 40 ms was a line it was always over.
        let l = live(Preset::Auto, "1920x1080");
        let mut b = Balancer::default();
        assert_eq!(run(&mut b, &l, &stats("1920x1080", 90, 0.0, 0), 0, 600), None);
        assert_eq!(run(&mut b, &l, &stats("1920x1080", 125, 0.0, 0), 601, 700), None);
    }

    #[test]
    fn a_round_trip_that_climbs_over_its_floor_still_struggles() {
        let l = live(Preset::Auto, "1920x1080");
        let mut b = Balancer::default();
        run(&mut b, &l, &stats("1920x1080", 90, 0.0, 0), 0, 70);
        assert_eq!(
            run(&mut b, &l, &stats("1920x1080", 140, 0.0, 0), 71, 100),
            Some((Advice::Step(Preset::Low), 81))
        );
    }

    #[test]
    fn auto_steps_back_up_after_clean_minutes_and_waits_longer_after_another_step_down() {
        let auto = live(Preset::Auto, "1920x1080");
        let down = stepped(Preset::Low, "1280x720", "1920x1080", "1920x1080");
        let bad = stats("1920x1080", 20, 9.0, 0);
        let clean = stats("1280x720", 20, 0.0, 0);
        let mut b = Balancer::default();
        assert_eq!(
            run(&mut b, &auto, &bad, 0, 100),
            Some((Advice::Step(Preset::Low), 70))
        );
        // Settled at 131, then five clean minutes.
        assert_eq!(run(&mut b, &down, &clean, 71, 430), None);
        assert_eq!(
            run(&mut b, &down, &clean, 431, 500),
            Some((Advice::Raise(Preset::Auto), 431))
        );
        // Back at Auto's size it struggles again: the next step up waits ten minutes.
        assert_eq!(
            run(&mut b, &auto, &bad, 432, 600),
            Some((Advice::Step(Preset::Low), 502))
        );
        assert_eq!(run(&mut b, &down, &clean, 503, 1162), None);
        assert_eq!(
            run(&mut b, &down, &clean, 1163, 1200),
            Some((Advice::Raise(Preset::Auto), 1163))
        );
    }

    #[test]
    fn a_step_up_goes_no_sharper_than_the_game_was_started_at() {
        let at_720 = stepped(Preset::Low, "1280x720", "2560x1440", "1920x1080");
        assert_eq!(higher(&at_720), Some(Preset::Balanced));
        let at_1080 = stepped(Preset::Balanced, "1920x1080", "2560x1440", "1920x1080");
        assert_eq!(higher(&at_1080), None);
        let ok = stepped(Preset::Balanced, "1920x1080", "2560x1440", "2560x1440");
        assert_eq!(higher(&ok), Some(Preset::Auto));
    }

    #[test]
    fn a_hand_picked_preset_is_never_stepped_up() {
        let l = live(Preset::Low, "1280x720");
        let mut b = Balancer::default();
        assert_eq!(run(&mut b, &l, &stats("1280x720", 20, 0.0, 0), 0, 1000), None);
        assert_eq!(higher(&l), None);
    }
}
