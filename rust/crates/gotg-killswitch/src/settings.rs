//! The settings table (docs/overlay-settings.md): what each row offers, the
//! value in effect, and the steps a choice turns into. Pure: the backends
//! that carry the steps out are `settings_apply`.
//!
//! The table is the environment's `share/gotg/settings.json`; the remembered
//! values are `~/.config/gotg/settings.json`, which only `gotg settings`
//! writes.

use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Choice {
    pub value: String,
    pub label: String,
}

/// How a choice reaches the running program.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Apply {
    /// CARDINAL values on gamescope's X root, one list per choice.
    Gamescope {
        atom: String,
        values: BTreeMap<String, Vec<u32>>,
    },
    /// One network command to RetroArch per choice (`command.h`).
    Retroarch { commands: BTreeMap<String, String> },
    /// The stream this machine plays: `apply.json`, which reconnects
    /// Moonlight (stream.rs builds these rows from `stream.json`).
    Stream(StreamField),
    /// Hotkeys pressed through Dolphin's Pipes device (`Pipes.cpp`): `reset`
    /// to a known end, then the choice's own presses.
    Pipe {
        fifo: String,
        reset: Vec<String>,
        presses: BTreeMap<String, Vec<String>>,
    },
    /// A hotkey that steps a ring of `length` values (Dolphin's aspect
    /// toggle), pressed until the read-back says the choice: where the ring
    /// is cannot be asked, only seen.
    Ring {
        fifo: String,
        button: String,
        length: u32,
    },
    /// Hotkeys typed into `class`'s focused X window (settings_keys.rs):
    /// `chord` steps a ring of the choices in `order`. Where the program
    /// cannot say where the ring is, the file `at` keeps it: the launch
    /// starts the program on it, and every press moves it.
    Keys {
        class: String,
        chord: Vec<String>,
        order: Vec<String>,
        at: Option<String>,
    },
    /// Hotkeys typed into `class`'s window: `reset` to a known end, then the
    /// choice's own keys (PCSX2's upscale, which stops at either end).
    KeysPresses {
        class: String,
        reset: Vec<String>,
        presses: BTreeMap<String, Vec<String>>,
    },
    /// Nothing live: the choice is kept in the file `at`, which the next
    /// launch writes into the emulator's config (Ryujinx's rows).
    Launch { at: String },
    /// A backend a later slice adds: the row is shown as "set", not applied.
    Later(String),
}

/// What a Dolphin screenshot says.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Measure {
    /// Internal resolution: the height over the GameCube's 480 lines, to the
    /// nearest whole (an XFB of 448 to 528 lines rounds right up to 4x).
    Scale,
    /// 1 for a 16:9 frame, 0 for a 4:3 one: wider than 3:2 or not.
    Shape,
}

impl Measure {
    pub fn of(self, width: u32, height: u32) -> u32 {
        let height = height.max(1);
        match self {
            Self::Scale => (height + 240) / 480,
            Self::Shape => u32::from(width * 2 > height * 3),
        }
    }
}

/// Which of a stream's choices a Stream row is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StreamField {
    Preset,
    Fps,
    Bitrate,
}

/// Where the value in effect is read from.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Read {
    /// What was last applied or remembered.
    Stored,
    Gamescope {
        atom: String,
    },
    /// The last line of `file` holding `after`, named by the first choice
    /// whose text it contains; `{state}` is the environment's state directory.
    Log {
        file: String,
        after: String,
        names: Vec<(String, String)>,
    },
    /// What Moonlight says the stream is (`stats.json`), as the choice
    /// among `values` that made it.
    Stream {
        field: StreamField,
        values: Vec<String>,
    },
    /// The speed in `class`'s window title, 0 or 1 (`settings_keys::speed`),
    /// named by `values`.
    Speed {
        class: String,
        values: Vec<(String, u32)>,
    },
    /// Ryujinx's screenshot, `key` typed into `class`'s window, saved in
    /// `dir` and measured as a scaled Switch frame (`settings_switch`),
    /// docked or not as its `config` says.
    KeyShot {
        class: String,
        key: String,
        dir: String,
        config: String,
        values: Vec<(String, u32)>,
    },
    /// A screenshot the program takes when `button` is pressed on `fifo`,
    /// saved under `dir`, measured and named by `values`.
    Screenshot {
        fifo: String,
        button: String,
        dir: String,
        measure: Measure,
        values: Vec<(String, u32)>,
    },
}

impl Read {
    /// A log only says what took effect once the program gets to it, so its
    /// read-back is waited on until it names the choice applied.
    /// So is a screenshot: one taken as Dolphin redraws at a new internal
    /// resolution can still be the frame before.
    pub fn settles(&self) -> bool {
        matches!(
            self,
            Self::Log { .. }
                | Self::Stream { .. }
                | Self::Screenshot { .. }
                | Self::Speed { .. }
                | Self::KeyShot { .. }
        )
    }

    /// What a read-back of `value` would be.
    pub fn raw_of(&self, value: &str) -> Option<Vec<u32>> {
        let at = match self {
            Self::Log { names, .. } => names.iter().position(|(choice, _)| choice == value)?,
            Self::Stream { values, .. } => values.iter().position(|v| v == value)?,
            Self::Screenshot { values, .. } | Self::Speed { values, .. } | Self::KeyShot { values, .. } => {
                return values.iter().find(|(v, _)| v == value).map(|(_, n)| vec![*n]);
            }
            _ => return None,
        };
        Some(vec![u32::try_from(at).ok()?])
    }

    /// The choice in effect in `log`'s text, as a raw read-back.
    pub fn from_log(&self, log: &str) -> Option<Vec<u32>> {
        let Self::Log { after, names, .. } = self else {
            return None;
        };
        let line = log.lines().rev().find(|l| l.contains(after.as_str()))?;
        let said = &line[line.find(after.as_str())? + after.len()..];
        let at = names.iter().position(|(_, text)| said.contains(text.as_str()))?;
        Some(vec![u32::try_from(at).ok()?])
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Row {
    pub id: String,
    pub section: String,
    pub label: String,
    pub choices: Vec<Choice>,
    pub default: String,
    pub apply: Apply,
    pub read: Read,
}

impl Row {
    pub fn index_of(&self, value: &str) -> Option<usize> {
        self.choices.iter().position(|c| c.value == value)
    }

    /// The backend this row needs in the session.
    pub fn needs(&self) -> Option<Backend> {
        match self.apply {
            Apply::Gamescope { .. } => Some(Backend::Gamescope),
            Apply::Retroarch { .. } => Some(Backend::Retroarch),
            Apply::Stream(_) => Some(Backend::Stream),
            Apply::Pipe { .. } | Apply::Ring { .. } => Some(Backend::Pipe),
            Apply::Keys { .. } | Apply::KeysPresses { .. } => Some(Backend::Keys),
            Apply::Launch { .. } | Apply::Later(_) => None,
        }
    }

    /// The choice a raw read-back names, by the apply table run backwards.
    pub fn choice_for(&self, raw: &[u32]) -> Option<&str> {
        if let Read::Log { names, .. } = &self.read {
            let at = usize::try_from(*raw.first()?).ok()?;
            return names.get(at).map(|(choice, _)| choice.as_str());
        }
        if let Read::Screenshot { values, .. } | Read::Speed { values, .. } | Read::KeyShot { values, .. } =
            &self.read
        {
            let raw = *raw.first()?;
            return values.iter().find(|(_, n)| *n == raw).map(|(v, _)| v.as_str());
        }
        if let Read::Stream { values, .. } = &self.read {
            return values
                .get(usize::try_from(*raw.first()?).ok()?)
                .map(String::as_str);
        }
        let Apply::Gamescope { values, .. } = &self.apply else {
            return None;
        };
        self.choices
            .iter()
            .find(|c| values.get(&c.value).is_some_and(|v| v.as_slice() == raw))
            .map(|c| c.value.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Backend {
    Gamescope,
    Retroarch,
    Stream,
    Pipe,
    Keys,
}

/// What this session has: a row whose backend is missing is not shown.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Session {
    pub gamescope: bool,
    pub retroarch: bool,
    pub stream: bool,
    /// A launch with a state directory, where a Dolphin row's FIFO lives.
    pub pipe: bool,
    /// An X display to type a hotkey on.
    pub keys: bool,
}

impl Session {
    pub fn has(&self, backend: Option<Backend>) -> bool {
        match backend {
            Some(Backend::Gamescope) => self.gamescope,
            Some(Backend::Retroarch) => self.retroarch,
            Some(Backend::Stream) => self.stream,
            Some(Backend::Pipe) => self.pipe,
            Some(Backend::Keys) => self.keys,
            None => true,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Table {
    pub rows: Vec<Row>,
    /// RetroArch's command port, where the environment runs RetroArch with
    /// network commands on (`{"retroarch": {"port": 55355}}`).
    pub retroarch_port: Option<u16>,
}

fn text<'a>(row: &'a Value, key: &str, at: &str) -> Result<&'a str, String> {
    row.get(key)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("{at}: no {key}"))
}

fn apply(row: &Value, choices: &[Choice], at: &str) -> Result<Apply, String> {
    let apply = row.get("apply").ok_or_else(|| format!("{at}: no apply"))?;
    let via = text(apply, "via", at)?;
    if via == "retroarch" {
        return retroarch(apply, choices, at);
    }
    if via == "pipe" {
        return pipe(apply, choices, at);
    }
    if via == "keys" {
        return keys(apply, choices, at);
    }
    if via == "launch" {
        return Ok(Apply::Launch {
            at: text(apply, "at", at)?.to_owned(),
        });
    }
    if via != "gamescope" {
        return Ok(Apply::Later(via.to_owned()));
    }
    let atom = text(apply, "atom", at)?.to_owned();
    let table = apply
        .get("values")
        .and_then(Value::as_object)
        .ok_or_else(|| format!("{at}: gamescope apply has no values"))?;
    let mut values = BTreeMap::new();
    for choice in choices {
        let raw = table
            .get(&choice.value)
            .ok_or_else(|| format!("{at}: no gamescope value for {}", choice.value))?;
        let list: Option<Vec<u32>> = match raw {
            Value::Array(items) => items
                .iter()
                .map(|n| n.as_u64().and_then(|n| u32::try_from(n).ok()))
                .collect(),
            n => n.as_u64().and_then(|n| u32::try_from(n).ok()).map(|n| vec![n]),
        };
        let list = list
            .filter(|l| !l.is_empty())
            .ok_or_else(|| format!("{at}: {} is not CARDINALs", choice.value))?;
        values.insert(choice.value.clone(), list);
    }
    Ok(Apply::Gamescope { atom, values })
}

fn retroarch(apply: &Value, choices: &[Choice], at: &str) -> Result<Apply, String> {
    let table = apply
        .get("commands")
        .and_then(Value::as_object)
        .ok_or_else(|| format!("{at}: retroarch apply has no commands"))?;
    let mut commands = BTreeMap::new();
    for choice in choices {
        let command = table
            .get(&choice.value)
            .and_then(Value::as_str)
            .filter(|c| !c.trim().is_empty())
            .ok_or_else(|| format!("{at}: no retroarch command for {}", choice.value))?;
        commands.insert(choice.value.clone(), command.to_owned());
    }
    Ok(Apply::Retroarch { commands })
}

fn buttons(list: Option<&Value>) -> Option<Vec<String>> {
    list?
        .as_array()?
        .iter()
        .map(|b| b.as_str().filter(|b| !b.is_empty()).map(str::to_owned))
        .collect()
}

fn pipe(apply: &Value, choices: &[Choice], at: &str) -> Result<Apply, String> {
    let fifo = text(apply, "fifo", at)?.to_owned();
    if let Some(button) = apply.get("cycle") {
        let button = button
            .as_str()
            .filter(|b| !b.is_empty())
            .ok_or_else(|| format!("{at}: a pipe cycle names no button"))?;
        let length = apply
            .get("length")
            .and_then(Value::as_u64)
            .and_then(|n| u32::try_from(n).ok())
            .filter(|n| *n >= 2)
            .ok_or_else(|| format!("{at}: a pipe cycle has no length"))?;
        return Ok(Apply::Ring {
            fifo,
            button: button.to_owned(),
            length,
        });
    }
    let reset = buttons(apply.get("reset")).unwrap_or_default();
    let table = apply
        .get("presses")
        .and_then(Value::as_object)
        .ok_or_else(|| format!("{at}: pipe apply has no presses"))?;
    let mut presses = BTreeMap::new();
    for choice in choices {
        let list = buttons(table.get(&choice.value))
            .ok_or_else(|| format!("{at}: no pipe presses for {}", choice.value))?;
        presses.insert(choice.value.clone(), list);
    }
    Ok(Apply::Pipe { fifo, reset, presses })
}

fn keys_presses(apply: &Value, choices: &[Choice], at: &str) -> Result<Apply, String> {
    let known = |keys: Vec<String>| match keys.iter().find(|k| crate::settings_keys::keysym(k).is_none()) {
        Some(name) => Err(format!("{at}: unknown key {name}")),
        None => Ok(keys),
    };
    let reset = known(buttons(apply.get("reset")).unwrap_or_default())?;
    let table = apply
        .get("presses")
        .and_then(Value::as_object)
        .ok_or_else(|| format!("{at}: keys presses is not a table"))?;
    let mut presses = BTreeMap::new();
    for choice in choices {
        let keys =
            buttons(table.get(&choice.value)).ok_or_else(|| format!("{at}: no keys for {}", choice.value))?;
        presses.insert(choice.value.clone(), known(keys)?);
    }
    Ok(Apply::KeysPresses {
        class: text(apply, "class", at)?.to_owned(),
        reset,
        presses,
    })
}

/// A read's `values`: the number each choice reads back as.
fn numbers(read: &Value, choices: &[Choice], at: &str) -> Result<Vec<(String, u32)>, String> {
    let said = read
        .get("values")
        .and_then(Value::as_object)
        .ok_or_else(|| format!("{at}: a read has no values"))?;
    choices
        .iter()
        .map(|c| {
            said.get(&c.value)
                .and_then(Value::as_u64)
                .and_then(|n| u32::try_from(n).ok())
                .map(|n| (c.value.clone(), n))
                .ok_or_else(|| format!("{at}: no read-back value for {}", c.value))
        })
        .collect()
}

fn keys(apply: &Value, choices: &[Choice], at: &str) -> Result<Apply, String> {
    if apply.get("presses").is_some() {
        return keys_presses(apply, choices, at);
    }
    let chord = buttons(apply.get("chord"))
        .filter(|c| !c.is_empty())
        .ok_or_else(|| format!("{at}: keys apply has no chord"))?;
    if let Some(name) = chord.iter().find(|k| crate::settings_keys::keysym(k).is_none()) {
        return Err(format!("{at}: unknown key {name}"));
    }
    let order = buttons(apply.get("order")).ok_or_else(|| format!("{at}: keys apply has no order"))?;
    // The ring may have places no choice offers (PCSX2's Stretch and 10:7).
    let mut sorted: Vec<&str> = order.iter().map(String::as_str).collect();
    sorted.sort_unstable();
    sorted.dedup();
    let once = |c: &Choice| order.iter().filter(|o| **o == c.value).count() == 1;
    if order.len() < 2 || sorted.len() != order.len() || !choices.iter().all(once) {
        return Err(format!("{at}: a keys order names every choice once"));
    }
    let kept = match apply.get("at") {
        None => None,
        Some(_) => Some(text(apply, "at", at)?.to_owned()),
    };
    Ok(Apply::Keys {
        class: text(apply, "class", at)?.to_owned(),
        chord,
        order,
        at: kept,
    })
}

fn read(row: &Value, apply: &Apply, choices: &[Choice], at: &str) -> Result<Read, String> {
    let Some(read) = row.get("read") else {
        return Ok(Read::Stored);
    };
    match text(read, "via", at)? {
        "stored" => Ok(Read::Stored),
        "gamescope" => {
            let Apply::Gamescope { atom, .. } = apply else {
                return Err(format!("{at}: a gamescope read needs a gamescope apply"));
            };
            Ok(Read::Gamescope { atom: atom.clone() })
        }
        "log" => {
            let said = read
                .get("values")
                .and_then(Value::as_object)
                .ok_or_else(|| format!("{at}: a log read has no values"))?;
            let names = choices
                .iter()
                .map(|c| {
                    said.get(&c.value)
                        .and_then(Value::as_str)
                        .filter(|t| !t.is_empty())
                        .map(|t| (c.value.clone(), t.to_owned()))
                        .ok_or_else(|| format!("{at}: no log text for {}", c.value))
                })
                .collect::<Result<_, _>>()?;
            Ok(Read::Log {
                file: text(read, "file", at)?.to_owned(),
                after: text(read, "after", at)?.to_owned(),
                names,
            })
        }
        "speed" => Ok(Read::Speed {
            class: text(read, "class", at)?.to_owned(),
            values: numbers(read, choices, at)?,
        }),
        "screenshot" if matches!(apply, Apply::Keys { .. }) => {
            if text(read, "measure", at)? != "switch" {
                return Err(format!("{at}: a screenshot by key measures a switch frame"));
            }
            let key = text(read, "key", at)?;
            if crate::settings_keys::keysym(key).is_none() {
                return Err(format!("{at}: unknown key {key}"));
            }
            let Apply::Keys { class, .. } = apply else {
                return Err(format!("{at}: a screenshot by key needs a keys apply"));
            };
            Ok(Read::KeyShot {
                class: class.clone(),
                key: key.to_owned(),
                dir: text(read, "dir", at)?.to_owned(),
                config: text(read, "config", at)?.to_owned(),
                values: numbers(read, choices, at)?,
            })
        }
        "screenshot" => {
            let fifo = match apply {
                Apply::Pipe { fifo, .. } | Apply::Ring { fifo, .. } => fifo.clone(),
                _ => return Err(format!("{at}: a screenshot read needs a pipe apply")),
            };
            let measure = match text(read, "measure", at)? {
                "scale" => Measure::Scale,
                "shape" => Measure::Shape,
                other => return Err(format!("{at}: unknown measure {other}")),
            };
            let values = numbers(read, choices, at)?;
            Ok(Read::Screenshot {
                fifo,
                button: text(read, "button", at)?.to_owned(),
                dir: text(read, "dir", at)?.to_owned(),
                measure,
                values,
            })
        }
        other => Err(format!("{at}: unknown read {other}")),
    }
}

impl Table {
    /// `{"rows": [...]}`, every row checked: a bad table is refused whole,
    /// so the menu never offers a choice that cannot be carried out.
    pub fn parse(text_in: &str) -> Result<Self, String> {
        let root: Value = serde_json::from_str(text_in).map_err(|e| e.to_string())?;
        let rows = root.get("rows").and_then(Value::as_array).ok_or("no rows")?;
        let mut out: Vec<Row> = Vec::new();
        for (n, row) in rows.iter().enumerate() {
            let at = format!("row {n}");
            let id = text(row, "id", &at)?.to_owned();
            let at = format!("row {id}");
            if out.iter().any(|r| r.id == id) {
                return Err(format!("{at}: twice"));
            }
            let choices: Vec<Choice> = row
                .get("choices")
                .and_then(Value::as_array)
                .ok_or_else(|| format!("{at}: no choices"))?
                .iter()
                .map(|c| {
                    let value = text(c, "value", &at)?.to_owned();
                    let label = c
                        .get("label")
                        .and_then(Value::as_str)
                        .unwrap_or(&value)
                        .to_owned();
                    Ok(Choice { value, label })
                })
                .collect::<Result<_, String>>()?;
            if choices.is_empty() {
                return Err(format!("{at}: no choices"));
            }
            let default = text(row, "default", &at)?.to_owned();
            if !choices.iter().any(|c| c.value == default) {
                return Err(format!("{at}: default {default} is not a choice"));
            }
            let apply = apply(row, &choices, &at)?;
            let read = read(row, &apply, &choices, &at)?;
            if matches!(apply, Apply::Ring { .. }) && !matches!(read, Read::Screenshot { .. }) {
                return Err(format!(
                    "{at}: a pipe cycle is stepped by its screenshot, and has none"
                ));
            }
            if let Apply::Keys { at: kept, order, .. } = &apply {
                if kept.is_none() && read == Read::Stored {
                    return Err(format!("{at}: a keys ring is kept in a file or read back"));
                }
                if kept.is_some() && order.first() != Some(&default) {
                    return Err(format!("{at}: a kept keys ring starts on its default"));
                }
            }
            out.push(Row {
                section: text(row, "section", &at)?.to_owned(),
                label: text(row, "label", &at)?.to_owned(),
                id,
                choices,
                default,
                apply,
                read,
            });
        }
        let retroarch_port = match root.get("retroarch") {
            None => None,
            Some(ra) => Some(
                ra.get("port")
                    .and_then(Value::as_u64)
                    .and_then(|p| u16::try_from(p).ok())
                    .filter(|p| *p != 0)
                    .ok_or("retroarch: no port")?,
            ),
        };
        Ok(Self {
            rows: out,
            retroarch_port,
        })
    }

    /// The environment's table, `GOTG_SETTINGS`; None, and a line on
    /// stderr, when it is named but unreadable.
    pub fn from_env() -> Option<Self> {
        let path = std::env::var_os("GOTG_SETTINGS").filter(|p| !p.is_empty())?;
        std::fs::read_to_string(&path)
            .map_err(|e| e.to_string())
            .and_then(|text| Self::parse(&text))
            .inspect_err(|why| crate::say!("{}: {why}", path.to_string_lossy()))
            .ok()
    }

    /// With `rows` after this table's own: the Stream section, while there
    /// is a stream.
    pub fn with_rows(mut self, rows: Vec<Row>) -> Self {
        self.rows.extend(rows);
        self
    }

    pub fn row(&self, id: &str) -> Option<&Row> {
        self.rows.iter().find(|r| r.id == id)
    }

    /// The sections in the table's order, each with the rows this session
    /// can carry out; empty sections are left out.
    pub fn sections(&self, session: Session) -> Vec<(String, Vec<usize>)> {
        self.sections_where(|_, row| session.has(row.needs()))
    }

    /// The sections of the rows `keep` takes, by their place and row.
    pub fn sections_where(&self, keep: impl Fn(usize, &Row) -> bool) -> Vec<(String, Vec<usize>)> {
        let mut out: Vec<(String, Vec<usize>)> = Vec::new();
        for (n, row) in self.rows.iter().enumerate() {
            if !keep(n, row) {
                continue;
            }
            match out.iter_mut().find(|(name, _)| *name == row.section) {
                Some((_, rows)) => rows.push(n),
                None => out.push((row.section.clone(), vec![n])),
            }
        }
        out
    }
}

/// One thing a backend does.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Step {
    Atom {
        atom: String,
        values: Vec<u32>,
    },
    /// One datagram to RetroArch's command port.
    Command(String),
    /// One of the stream's choices, the others kept: Moonlight reconnects.
    Stream {
        field: StreamField,
        value: String,
    },
    /// Buttons pressed and released in turn on a Pipes FIFO.
    Press {
        fifo: String,
        buttons: Vec<String>,
    },
    /// A ring stepped, one press at a time, until it reads as the choice
    /// (`settings_apply::run`): at most `length - 1` presses.
    Ring {
        fifo: String,
        button: String,
        length: u32,
    },
    /// A hotkey typed `times` into `class`'s window, once it has the focus.
    Keys {
        class: String,
        chord: Vec<String>,
        times: u32,
    },
    /// A hotkey ring kept in the file `at`, stepped from where it says to
    /// `value`.
    KeysKept {
        class: String,
        chord: Vec<String>,
        order: Vec<String>,
        value: String,
        at: String,
    },
    /// A hotkey ring stepped until it reads as the choice, like `Ring`.
    KeysRing {
        class: String,
        chord: Vec<String>,
        length: u32,
    },
    /// The choice written to the file `at`, for the next launch.
    Keep {
        value: String,
        at: String,
    },
}

impl Step {
    /// How long it may take: a reconnect is a Moonlight quit and a new
    /// stream, about 8 s (docs/stream-settings.md).
    ///
    /// A press waits for Dolphin to open its FIFO, which it does a few
    /// seconds into a launch: a remembered choice is restored then.
    pub fn time(&self) -> std::time::Duration {
        std::time::Duration::from_secs(match self {
            Self::Stream { .. }
            | Self::Press { .. }
            | Self::Ring { .. }
            | Self::Keys { .. }
            | Self::KeysKept { .. }
            | Self::KeysRing { .. } => 20,
            _ => 2,
        })
    }
}

/// What choosing `value` on `row` does, in order.
pub fn plan(row: &Row, value: &str) -> Result<Vec<Step>, String> {
    if row.index_of(value).is_none() {
        return Err(format!("{} has no choice {value}", row.id));
    }
    match &row.apply {
        Apply::Gamescope { atom, values } => Ok(vec![Step::Atom {
            atom: atom.clone(),
            values: values.get(value).cloned().unwrap_or_default(),
        }]),
        Apply::Retroarch { commands } => Ok(vec![Step::Command(
            commands.get(value).cloned().unwrap_or_default(),
        )]),
        Apply::Stream(field) => Ok(vec![Step::Stream {
            field: *field,
            value: value.to_owned(),
        }]),
        Apply::Pipe { fifo, reset, presses } => Ok(vec![Step::Press {
            fifo: fifo.clone(),
            buttons: reset
                .iter()
                .chain(presses.get(value).into_iter().flatten())
                .cloned()
                .collect(),
        }]),
        Apply::Ring { fifo, button, length } => Ok(vec![Step::Ring {
            fifo: fifo.clone(),
            button: button.clone(),
            length: *length,
        }]),
        Apply::Keys {
            class,
            chord,
            order,
            at: Some(at),
        } => Ok(vec![Step::KeysKept {
            class: class.clone(),
            chord: chord.clone(),
            order: order.clone(),
            value: value.to_owned(),
            at: at.clone(),
        }]),
        Apply::Keys {
            class,
            chord,
            order,
            at: None,
        } => Ok(vec![Step::KeysRing {
            class: class.clone(),
            chord: chord.clone(),
            length: u32::try_from(order.len()).map_err(|e| e.to_string())?,
        }]),
        Apply::KeysPresses {
            class,
            reset,
            presses,
        } => {
            let mut steps: Vec<Step> = Vec::new();
            for key in reset.iter().chain(presses.get(value).into_iter().flatten()) {
                match steps.last_mut() {
                    Some(Step::Keys { chord, times, .. }) if chord[0] == *key => *times += 1,
                    _ => steps.push(Step::Keys {
                        class: class.clone(),
                        chord: vec![key.clone()],
                        times: 1,
                    }),
                }
            }
            Ok(steps)
        }
        Apply::Launch { at } => Ok(vec![Step::Keep {
            value: value.to_owned(),
            at: at.clone(),
        }]),
        Apply::Later(via) => Err(format!("{}: {via} is not built yet", row.id)),
    }
}

/// Which remembered layer a value came from; later wins.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Layer {
    Default,
    Machine,
    Console,
    Game,
}

/// Where in the store a session's values are: `<machine>-<display>`, the
/// console and the game.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Scope {
    pub machine: String,
    pub console: String,
    pub game: String,
}

impl Scope {
    /// `GOTG_SETTINGS_SCOPE`, "<machine> <console> <game>" as the launcher
    /// says it (`settings_machine`, the platform, the attr).
    pub fn from_env() -> Option<Self> {
        let text = std::env::var("GOTG_SETTINGS_SCOPE").ok()?;
        let mut words = text.split_whitespace().map(str::to_owned);
        let scope = Self {
            machine: words.next()?,
            console: words.next()?,
            game: words.next()?,
        };
        words.next().is_none().then_some(scope)
    }
}

/// `gotg settings`'s file, as it names it; `{}` when there is none or it
/// is not JSON, so a broken store costs the remembered values and nothing more.
pub fn read_store() -> Value {
    let dir = std::env::var_os("GOTG_CONFIG_DIR")
        .map(std::path::PathBuf::from)
        .or_else(|| std::env::var_os("XDG_CONFIG_HOME").map(|d| std::path::Path::new(&d).join("gotg")))
        .or_else(|| std::env::var_os("HOME").map(|d| std::path::Path::new(&d).join(".config/gotg")));
    dir.and_then(|d| std::fs::read_to_string(d.join("settings.json")).ok())
        .and_then(|text| serde_json::from_str(&text).ok())
        .unwrap_or_else(|| Value::Object(Default::default()))
}

/// Each row's value and its layer. The store is
/// `{"<machine>": {"machine": {id: v}, "console": {"<console>": {id: v}},
/// "game": {"<console>/<game>": {id: v}}}}`; a value that is not one of the
/// row's choices is skipped, so an old store never breaks the menu.
pub fn resolve(table: &Table, store: &Value, scope: &Scope) -> BTreeMap<String, (String, Layer)> {
    let machine = store.get(&scope.machine);
    let layers = [
        (Layer::Machine, machine.and_then(|m| m.get("machine"))),
        (
            Layer::Console,
            machine.and_then(|m| m.get("console")?.get(&scope.console)),
        ),
        (
            Layer::Game,
            machine.and_then(|m| m.get("game")?.get(format!("{}/{}", scope.console, scope.game))),
        ),
    ];
    table
        .rows
        .iter()
        .map(|row| {
            let mut now = (row.default.clone(), Layer::Default);
            for (layer, values) in &layers {
                if let Some(v) = values
                    .and_then(|vs| vs.get(&row.id))
                    .and_then(Value::as_str)
                    .filter(|v| row.index_of(v).is_some())
                {
                    now = (v.to_owned(), *layer);
                }
            }
            (row.id.clone(), now)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn scaler() -> Value {
        json!({ "id": "video.scaler", "section": "Video", "label": "Scaling",
            "choices": [ {"value": "fit", "label": "Fit"},
                         {"value": "integer", "label": "Integer"},
                         {"value": "stretch", "label": "Stretch"} ],
            "default": "fit",
            "apply": { "via": "gamescope", "atom": "GAMESCOPE_NEW_SCALING_SCALER",
                       "values": { "fit": 2, "integer": [1], "stretch": 4 } },
            "read": { "via": "gamescope" } })
    }

    fn table(rows: Vec<Value>) -> Result<Table, String> {
        Table::parse(&json!({ "rows": rows }).to_string())
    }

    #[test]
    fn a_gamescope_row_plans_its_atom() {
        let t = table(vec![scaler()]).expect("parses");
        let row = t.row("video.scaler").expect("row");
        assert_eq!(
            plan(row, "stretch"),
            Ok(vec![Step::Atom {
                atom: "GAMESCOPE_NEW_SCALING_SCALER".into(),
                values: vec![4]
            }])
        );
        assert!(plan(row, "fill").is_err(), "not a choice");
        assert_eq!(row.choice_for(&[1]), Some("integer"));
        assert_eq!(row.choice_for(&[3]), None);
        assert_eq!(
            row.read,
            Read::Gamescope {
                atom: "GAMESCOPE_NEW_SCALING_SCALER".into()
            }
        );
    }

    #[test]
    fn a_log_read_names_the_choice_in_the_last_line_that_says_so() {
        let row = json!({ "id": "video.shader", "section": "Video", "label": "Shader",
            "choices": [ {"value": "nearest"}, {"value": "bilinear"} ], "default": "nearest",
            "apply": { "via": "retroarch", "commands": {
                "nearest": "SET_SHADER /s/nearest.slangp", "bilinear": "SET_SHADER /s/bilinear.slangp" } },
            "read": { "via": "log", "file": "{state}/ra.log", "after": "[Shaders] Applying shader:",
                "values": { "nearest": "/nearest.slangp", "bilinear": "/bilinear.slangp" } } });
        let t = table(vec![row.clone()]).expect("parses");
        let r = &t.rows[0];
        let log = "[INFO] [Shaders] Applying shader: \"/s/bilinear.slangp\".\n\
                   [INFO] [Shaders] Applying shader: \"/s/nearest.slangp\".\n\
                   [INFO] [Video] bilinear.slangp is a word here\n";
        assert_eq!(r.read.from_log(log), Some(vec![0]));
        assert_eq!(r.choice_for(&[0]), Some("nearest"));
        assert_eq!(r.read.raw_of("bilinear"), Some(vec![1]));
        assert_eq!(r.read.from_log("[INFO] [Video] nothing yet\n"), None);
        assert!(r.read.settles());
        let mut short = row;
        short["read"]["values"] = json!({ "nearest": "/nearest.slangp" });
        assert!(table(vec![short]).is_err());
    }

    fn dolphin_rows() -> Vec<Value> {
        let shot = |measure: &str, values: Value| {
            json!({ "via": "screenshot", "button": "Y", "dir": "{state}/shots",
                    "measure": measure, "values": values })
        };
        vec![
            json!({ "id": "video.resolution", "section": "Video", "label": "Resolution",
                "choices": [ {"value": "1"}, {"value": "2"}, {"value": "3"} ], "default": "1",
                "apply": { "via": "pipe", "fifo": "{state}/Pipes/gotg", "reset": ["X", "X"],
                           "presses": { "1": ["B"], "2": ["B", "B"], "3": ["B", "B", "B"] } },
                "read": shot("scale", json!({ "1": 1, "2": 2, "3": 3 })) }),
            json!({ "id": "video.aspect", "section": "Video", "label": "Aspect",
                "choices": [ {"value": "4:3"}, {"value": "16:9"} ], "default": "4:3",
                "apply": { "via": "pipe", "fifo": "{state}/Pipes/gotg", "cycle": "A", "length": 4 },
                "read": shot("shape", json!({ "4:3": 0, "16:9": 1 })) }),
        ]
    }

    #[test]
    fn a_pipe_row_presses_down_to_its_floor_then_up_to_the_choice() {
        let t = table(dolphin_rows()).expect("parses");
        let res = t.row("video.resolution").expect("row");
        assert_eq!(res.needs(), Some(Backend::Pipe));
        assert_eq!(
            plan(res, "2"),
            Ok(vec![Step::Press {
                fifo: "{state}/Pipes/gotg".into(),
                buttons: ["X", "X", "B", "B"].map(String::from).to_vec(),
            }])
        );
        assert_eq!(res.read.raw_of("3"), Some(vec![3]));
        assert_eq!(res.choice_for(&[2]), Some("2"));
        assert_eq!(res.choice_for(&[5]), None);
        assert!(res.read.settles(), "a screenshot can be of the frame before");
        let aspect = t.row("video.aspect").expect("row");
        assert_eq!(
            plan(aspect, "16:9"),
            Ok(vec![Step::Ring {
                fifo: "{state}/Pipes/gotg".into(),
                button: "A".into(),
                length: 4,
            }])
        );
        assert_eq!(aspect.choice_for(&[1]), Some("16:9"));
        let only = |s: Session| t.sections(s).first().map_or(0, |(_, rows)| rows.len());
        assert_eq!(only(Session::default()), 0, "no state directory, no FIFO");
        assert_eq!(
            only(Session {
                pipe: true,
                ..Default::default()
            }),
            2
        );
    }

    #[test]
    fn a_bad_pipe_row_refuses_the_table() {
        let mut no_length = dolphin_rows();
        no_length[1]["apply"]["length"] = json!(1);
        assert!(table(no_length).is_err());
        let mut unseen = dolphin_rows();
        unseen[1]["read"] = json!({ "via": "stored" });
        assert!(table(unseen).is_err(), "a ring is stepped until it is seen");
        let mut no_presses = dolphin_rows();
        no_presses[0]["apply"]["presses"] = json!({ "1": ["B"] });
        assert!(table(no_presses).is_err());
        let mut shot_of_gamescope = vec![scaler()];
        shot_of_gamescope[0]["read"] =
            json!({ "via": "screenshot", "button": "Y", "dir": "d", "measure": "scale", "values": {} });
        assert!(table(shot_of_gamescope).is_err());
    }

    #[test]
    fn a_screenshot_measures_dolphins_frames() {
        // Sizes of the check's own homebrew in Dolphin 2609 (settings-dolphin).
        assert_eq!(Measure::Scale.of(640, 527), 1);
        assert_eq!(Measure::Scale.of(1280, 1054), 2);
        assert_eq!(Measure::Scale.of(3350, 1440), 3);
        assert_eq!(Measure::Scale.of(2560, 2108), 4);
        assert_eq!(Measure::Shape.of(640, 527), 0);
        assert_eq!(Measure::Shape.of(778, 480), 1);
        assert_eq!(Measure::Shape.of(640, 480), 0);
        assert_eq!(Measure::Shape.of(854, 480), 1);
    }

    fn pcsx2_rows() -> Vec<Value> {
        let log = |after: &str, values: Value| json!({ "via": "log", "file": "{state}/emulog.txt", "after": after, "values": values });
        vec![
            json!({ "id": "video.resolution", "section": "Video", "label": "Resolution",
                "choices": [ {"value": "1"}, {"value": "2"}, {"value": "3"} ], "default": "1",
                "apply": { "via": "keys", "class": "pcsx2-qt", "reset": ["F9", "F9", "F9"],
                           "presses": { "1": [], "2": ["F10"], "3": ["F10", "F10"] } },
                "read": log("OSD [UpscaleMultiplierChanged]:",
                            json!({ "1": "native resolution", "2": " 2x.", "3": " 3x." })) }),
            json!({ "id": "video.aspect", "section": "Video", "label": "Aspect",
                "choices": [ {"value": "auto"}, {"value": "4:3"}, {"value": "16:9"} ], "default": "auto",
                "apply": { "via": "keys", "class": "pcsx2-qt", "chord": ["F11"],
                           "order": ["stretch", "auto", "4:3", "16:9", "10:7"] },
                "read": log("OSD [CycleAspectRatio]:",
                            json!({ "auto": "'Auto 4:3/3:2'", "4:3": "'4:3'", "16:9": "'16:9'" })) }),
        ]
    }

    #[test]
    fn a_keys_row_presses_down_to_its_floor_then_up_to_the_choice() {
        let t = table(pcsx2_rows()).expect("parses");
        let res = t.row("video.resolution").expect("row");
        assert_eq!(res.needs(), Some(Backend::Keys));
        let keys = |key: &str, times| Step::Keys {
            class: "pcsx2-qt".into(),
            chord: vec![key.into()],
            times,
        };
        assert_eq!(plan(res, "3"), Ok(vec![keys("F9", 3), keys("F10", 2)]));
        assert_eq!(plan(res, "1"), Ok(vec![keys("F9", 3)]));
        let said = |line: &str| res.read.from_log(&format!("[ 1.0] {line}\n"));
        assert_eq!(
            said("OSD [UpscaleMultiplierChanged]: Upscale multiplier set to native resolution. (640 x 448)"),
            Some(vec![0])
        );
        assert_eq!(
            said("OSD [UpscaleMultiplierChanged]: Upscale multiplier increased to 12x. (7680 x 5376)"),
            None,
            "12x is not 2x"
        );
    }

    #[test]
    fn a_keys_ring_may_pass_places_no_choice_offers() {
        let t = table(pcsx2_rows()).expect("parses");
        let aspect = t.row("video.aspect").expect("row");
        assert_eq!(
            plan(aspect, "16:9"),
            Ok(vec![Step::KeysRing {
                class: "pcsx2-qt".into(),
                chord: vec!["F11".into()],
                length: 5,
            }])
        );
        let said = |line: &str| aspect.read.from_log(&format!("[ 1.0] {line}\n"));
        assert_eq!(
            said("OSD [CycleAspectRatio]: Aspect ratio set to '4:3'."),
            Some(vec![1])
        );
        assert_eq!(
            said("OSD [CycleAspectRatio]: Aspect ratio set to 'Auto 4:3/3:2'."),
            Some(vec![0])
        );
        assert_eq!(
            said("OSD [CycleAspectRatio]: Aspect ratio set to 'Stretch'."),
            None
        );
        let mut missing = pcsx2_rows();
        missing[1]["apply"]["order"] = json!(["stretch", "auto", "4:3", "10:7"]);
        assert!(table(missing).is_err(), "16:9 is on no place of the ring");
        let mut twice = pcsx2_rows();
        twice[1]["apply"]["order"] = json!(["auto", "4:3", "16:9", "4:3"]);
        assert!(table(twice).is_err());
        let mut unknown = pcsx2_rows();
        unknown[0]["apply"]["presses"]["2"] = json!(["F1"]);
        assert!(table(unknown).is_err());
        let mut short = pcsx2_rows();
        short[0]["apply"]["presses"] = json!({ "1": [], "2": ["F10"] });
        assert!(table(short).is_err());
    }

    #[test]
    fn a_retroarch_row_plans_its_command_and_needs_retroarch() {
        let shader = json!({ "id": "video.shader", "section": "Video", "label": "Filter",
            "choices": [ {"value": "sharp"}, {"value": "smooth"} ], "default": "sharp",
            "apply": { "via": "retroarch", "commands": {
                "sharp": "SET_SHADER /s/sharp.slangp", "smooth": "SET_SHADER /s/smooth.slangp" } } });
        let t = table(vec![shader.clone()]).expect("parses");
        let row = &t.rows[0];
        assert_eq!(
            plan(row, "smooth"),
            Ok(vec![Step::Command("SET_SHADER /s/smooth.slangp".into())])
        );
        assert_eq!(row.read, Read::Stored);
        assert_eq!(
            t.sections(Session {
                gamescope: true,
                ..Default::default()
            }),
            vec![]
        );
        let retroarch = Session {
            retroarch: true,
            ..Default::default()
        };
        assert_eq!(t.sections(retroarch), vec![("Video".into(), vec![0])]);
        let ported = Table::parse(&json!({ "rows": [], "retroarch": { "port": 55355 } }).to_string());
        assert_eq!(ported.map(|t| t.retroarch_port), Ok(Some(55355)));
        assert!(Table::parse(&json!({ "rows": [], "retroarch": {} }).to_string()).is_err());
        let mut missing = shader;
        missing["apply"]["commands"]["smooth"] = json!(" ");
        assert!(table(vec![missing]).is_err());
    }

    #[test]
    fn a_bad_row_refuses_the_table() {
        let mut no_value = scaler();
        no_value["apply"]["values"]
            .as_object_mut()
            .expect("object")
            .remove("integer");
        assert!(table(vec![no_value]).is_err());
        let mut bad_default = scaler();
        bad_default["default"] = json!("fill");
        assert!(table(vec![bad_default]).is_err());
        let mut negative = scaler();
        negative["apply"]["values"]["fit"] = json!(-1);
        assert!(table(vec![negative]).is_err());
        assert!(table(vec![scaler(), scaler()]).is_err(), "an id twice");
        let mut no_choices = scaler();
        no_choices["choices"] = json!([]);
        assert!(table(vec![no_choices]).is_err());
    }

    #[test]
    fn sections_keep_the_tables_order_and_drop_absent_backends() {
        let later = json!({ "id": "audio.volume", "section": "Audio", "label": "Volume",
            "choices": [{"value": "100"}], "default": "100",
            "apply": { "via": "pactl" } });
        let mut filter = scaler();
        filter["id"] = json!("video.filter");
        let t = table(vec![scaler(), later, filter]).expect("parses");
        assert_eq!(
            t.sections(Session {
                gamescope: true,
                ..Default::default()
            }),
            vec![("Video".into(), vec![0, 2]), ("Audio".into(), vec![1])]
        );
        assert_eq!(t.sections(Session::default()), vec![("Audio".into(), vec![1])]);
        assert!(plan(&t.rows[1], "100").is_err(), "pactl is a later slice");
        assert_eq!(t.rows[1].choices[0].label, "100", "label defaults to value");
    }

    fn ryujinx() -> Vec<Value> {
        let scales = json!([{"value": "1"}, {"value": "2"}, {"value": "3"}, {"value": "4"}]);
        vec![
            json!({ "id": "video.res_scale", "section": "Video", "label": "Resolution",
                "choices": scales, "default": "1",
                "apply": { "via": "keys", "class": "Ryujinx", "chord": ["F6"],
                    "order": ["1", "2", "3", "4"] },
                "read": { "via": "screenshot", "key": "F8", "measure": "switch",
                    "dir": "{state}/shots", "config": "{state}/Config.json",
                    "values": { "1": 1, "2": 2, "3": 3, "4": 4 } } }),
            json!({ "id": "video.docked", "section": "Video", "label": "Docked",
                "choices": [{"value": "on"}, {"value": "off"}], "default": "on",
                "apply": { "via": "launch", "at": "{state}/settings/video.docked" } }),
        ]
    }

    #[test]
    fn ryujinx_rows_step_a_ring_its_screenshot_reads_or_wait_for_a_launch() {
        let t = table(ryujinx()).expect("parses");
        assert_eq!(t.rows[0].needs(), Some(Backend::Keys));
        assert_eq!(
            plan(&t.rows[0], "3"),
            Ok(vec![Step::KeysRing {
                class: "Ryujinx".into(),
                chord: vec!["F6".into()],
                length: 4,
            }])
        );
        assert_eq!(t.rows[0].read.raw_of("3"), Some(vec![3]));
        assert_eq!(t.rows[0].choice_for(&[4]), Some("4"));
        assert!(t.rows[0].read.settles());
        assert_eq!(t.rows[1].needs(), None, "shown wherever there is a table");
        assert_eq!(t.rows[1].read, Read::Stored);
        assert_eq!(
            plan(&t.rows[1], "off"),
            Ok(vec![Step::Keep {
                value: "off".into(),
                at: "{state}/settings/video.docked".into(),
            }])
        );
        let mut rows = ryujinx();
        rows[0]["read"]["key"] = json!("F13");
        assert!(table(rows).is_err(), "not a key a table may name");
        let mut rows = ryujinx();
        rows[0]["read"]["measure"] = json!("size");
        assert!(table(rows).is_err());
        let mut rows = ryujinx();
        rows[1]["apply"].as_object_mut().expect("object").remove("at");
        assert!(table(rows).is_err(), "a launch row says where it is kept");
    }

    #[test]
    fn the_game_beats_the_console_beats_the_machine() {
        let t = table(vec![scaler()]).expect("parses");
        let scope = Scope {
            machine: "deck-handheld".into(),
            console: "gb".into(),
            game: "Tetris.gb".into(),
        };
        let at = |store: Value| resolve(&t, &store, &scope)["video.scaler"].clone();
        assert_eq!(at(json!({})), ("fit".into(), Layer::Default));
        let machine = json!({ "deck-handheld": { "machine": { "video.scaler": "integer" } } });
        assert_eq!(at(machine.clone()), ("integer".into(), Layer::Machine));
        let mut console = machine.clone();
        console["deck-handheld"]["console"] = json!({ "gb": { "video.scaler": "stretch" } });
        assert_eq!(at(console.clone()), ("stretch".into(), Layer::Console));
        let mut game = console.clone();
        game["deck-handheld"]["game"] = json!({ "gb/Tetris.gb": { "video.scaler": "fit" } });
        assert_eq!(at(game), ("fit".into(), Layer::Game));
        let mut stale = console;
        stale["deck-handheld"]["game"] = json!({ "gb/Tetris.gb": { "video.scaler": "fill" } });
        assert_eq!(at(stale), ("stretch".into(), Layer::Console), "not a choice");
        let other = json!({ "deck-docked": { "machine": { "video.scaler": "integer" } } });
        assert_eq!(at(other), ("fit".into(), Layer::Default));
    }
}
