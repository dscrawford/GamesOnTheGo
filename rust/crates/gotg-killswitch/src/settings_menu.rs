//! The menu's settings sections (Video, Audio...): one row per section in the
//! menu, and, opened, a panel where up and down choose a setting, left and
//! right a choice, A applies it, X puts back the default and B steps back.
//! The menu stays down through an apply; each line says whether its value is
//! in effect, being applied, or failed. Pure: the apply is the loop's.

use crate::settings::{Layer, Row, Session, Table};
use std::collections::BTreeMap;

/// A failure is said this long, then the line shows the value in effect.
pub const FAILED_SECONDS: f64 = 2.0;
/// Lines a section shows: a frame's worth.
pub const LINES_MAX: usize = 8;
/// Sections the menu lists.
pub const SECTIONS_MAX: usize = 6;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum State {
    /// Read back from the program: this is what it does now.
    Now,
    /// Remembered or last applied, with no read-back.
    #[default]
    Set,
    Applying,
    Failed,
}

impl State {
    pub fn index(self) -> u32 {
        self as u32
    }

    pub fn from_index(at: u32) -> Self {
        [Self::Now, Self::Set, Self::Applying, Self::Failed][(at as usize).min(3)]
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Line {
    /// The row's place in the table, which is how the painter names it.
    pub at: usize,
    pub id: String,
    pub values: Vec<String>,
    pub default: usize,
    /// The value in effect, and the one under the cursor.
    pub now: usize,
    pub picked: usize,
    pub state: State,
    failed_until: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Section {
    pub name: String,
    pub lines: Vec<Line>,
}

/// What the presses of one frame were, as the menu read them.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Edges {
    pub up: bool,
    pub down: bool,
    pub left: bool,
    pub right: bool,
    pub a: bool,
    pub x: bool,
    pub b: bool,
}

/// What the panel asks for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Ask {
    Apply {
        id: String,
        value: String,
    },
    /// B: back to the menu's rows.
    Leave,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Settings {
    pub sections: Vec<Section>,
    /// The open section and the line the cursor is on.
    pub open: Option<(usize, usize)>,
}

impl Settings {
    /// The rows this session can carry out, at the values `resolved` says;
    /// a row read from its program shows "set" until the first read-back.
    pub fn new(table: &Table, session: Session, resolved: &BTreeMap<String, (String, Layer)>) -> Self {
        let sections = table
            .sections(session)
            .into_iter()
            .take(SECTIONS_MAX)
            .map(|(name, rows)| Section {
                name,
                lines: rows
                    .into_iter()
                    .take(LINES_MAX)
                    .map(|at| line(at, &table.rows[at], resolved))
                    .collect(),
            })
            .collect();
        Self { sections, open: None }
    }

    /// A bit per table row shown, in table order: how the painter finds the
    /// same sections in its copy of the table.
    pub fn shown(&self) -> u32 {
        self.sections
            .iter()
            .flat_map(|s| &s.lines)
            .filter(|l| l.at < 32)
            .fold(0, |mask, l| mask | 1 << l.at)
    }

    pub fn open_section(&mut self, section: usize) {
        if section < self.sections.len() {
            self.open = Some((section, 0));
        }
    }

    pub fn tick(&mut self, edges: Edges, now: f64) -> Option<Ask> {
        self.expire(now);
        let (section, at) = self.open?;
        if edges.b {
            self.open = None;
            return Some(Ask::Leave);
        }
        let lines = &mut self.sections.get_mut(section)?.lines;
        let count = lines.len();
        let at = if edges.down {
            (at + 1).min(count.saturating_sub(1))
        } else if edges.up {
            at.saturating_sub(1)
        } else {
            at
        };
        self.open = Some((section, at));
        let line = lines.get_mut(at)?;
        if line.state == State::Applying {
            return None;
        }
        if edges.right {
            line.picked = (line.picked + 1).min(line.values.len() - 1);
        } else if edges.left {
            line.picked = line.picked.saturating_sub(1);
        }
        if edges.x {
            line.picked = line.default;
        }
        if edges.a || edges.x {
            line.state = State::Applying;
            return Some(Ask::Apply {
                id: line.id.clone(),
                value: line.values[line.picked].clone(),
            });
        }
        None
    }

    /// The program said: `read` is the value it reads back as, if it can.
    pub fn applied(&mut self, id: &str, value: &str, read: Option<&str>) {
        let Some(line) = self.line_mut(id) else { return };
        let effect = read.unwrap_or(value);
        if let Some(at) = line.values.iter().position(|v| v == effect) {
            line.now = at;
            line.picked = at;
        }
        line.state = if read.is_some() { State::Now } else { State::Set };
    }

    pub fn failed(&mut self, id: &str, now: f64) {
        if let Some(line) = self.line_mut(id) {
            line.state = State::Failed;
            line.failed_until = now + FAILED_SECONDS;
        }
    }

    fn expire(&mut self, now: f64) {
        for line in self.sections.iter_mut().flat_map(|s| &mut s.lines) {
            if line.state == State::Failed && now >= line.failed_until {
                line.state = State::Set;
                line.picked = line.now;
            }
        }
    }

    fn line_mut(&mut self, id: &str) -> Option<&mut Line> {
        self.sections
            .iter_mut()
            .flat_map(|s| &mut s.lines)
            .find(|l| l.id == id)
    }
}

fn line(at: usize, row: &Row, resolved: &BTreeMap<String, (String, Layer)>) -> Line {
    let default = row.index_of(&row.default).unwrap_or(0);
    let now = resolved
        .get(&row.id)
        .and_then(|(value, _)| row.index_of(value))
        .unwrap_or(default);
    Line {
        at,
        id: row.id.clone(),
        values: row.choices.iter().map(|c| c.value.clone()).collect(),
        default,
        now,
        picked: now,
        state: State::Set,
        failed_until: 0.0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settings::{Scope, resolve};
    use serde_json::json;

    fn table() -> Table {
        let gamescope = |id: &str, values: serde_json::Value| {
            json!({ "id": id, "section": "Video", "label": id,
                "choices": values.as_object().map(|o| o.keys().map(|k| json!({"value": k})).collect::<Vec<_>>()),
                "default": values.as_object().and_then(|o| o.keys().next().cloned()),
                "apply": { "via": "gamescope", "atom": "A", "values": values },
                "read": { "via": "gamescope" } })
        };
        let rows = json!([
            gamescope("video.filter", json!({"linear": 0, "nearest": 1})),
            { "id": "audio.volume", "section": "Audio", "label": "Volume",
              "choices": [{"value": "50"}, {"value": "100"}], "default": "100",
              "apply": { "via": "pactl" } },
            gamescope("video.scaler", json!({"auto": 0, "fit": 2, "stretch": 4})),
        ]);
        Table::parse(&json!({ "rows": rows }).to_string()).expect("table")
    }

    fn settings(session: Session) -> Settings {
        let t = table();
        let scope = Scope {
            machine: "deck-handheld".into(),
            console: "gb".into(),
            game: "x".into(),
        };
        let store = json!({"deck-handheld": {"machine": {"video.scaler": "fit"}}});
        Settings::new(&t, session, &resolve(&t, &store, &scope))
    }

    const A: Edges = Edges {
        a: true,
        up: false,
        down: false,
        left: false,
        right: false,
        x: false,
        b: false,
    };

    #[test]
    fn sections_follow_the_session_and_start_at_the_remembered_value() {
        let s = settings(Session {
            gamescope: true,
            ..Default::default()
        });
        let names: Vec<&str> = s.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, ["Video", "Audio"]);
        let scaler = &s.sections[0].lines[1];
        assert_eq!(
            (scaler.id.as_str(), scaler.now, scaler.default),
            ("video.scaler", 1, 0)
        );
        assert_eq!(s.shown(), 0b111);
        let without = settings(Session::default());
        assert_eq!(without.sections.len(), 1);
        assert_eq!(without.shown(), 0b010);
    }

    #[test]
    fn right_then_a_applies_the_next_choice_and_the_read_back_settles_it() {
        let mut s = settings(Session {
            gamescope: true,
            ..Default::default()
        });
        assert_eq!(s.tick(A, 0.0), None, "closed: nothing");
        s.open_section(0);
        let down = Edges {
            down: true,
            ..Edges::default()
        };
        let right = Edges {
            right: true,
            ..Edges::default()
        };
        assert_eq!(s.tick(down, 0.0), None);
        assert_eq!(s.tick(right, 0.0), None);
        assert_eq!(s.tick(right, 0.0), None, "no further than the last");
        assert_eq!(
            s.tick(A, 0.0),
            Some(Ask::Apply {
                id: "video.scaler".into(),
                value: "stretch".into()
            })
        );
        assert_eq!(s.sections[0].lines[1].state, State::Applying);
        assert_eq!(s.tick(Edges { left: true, ..A }, 0.1), None, "applying: held");
        s.applied("video.scaler", "stretch", Some("stretch"));
        let line = &s.sections[0].lines[1];
        assert_eq!((line.now, line.picked, line.state), (2, 2, State::Now));
    }

    #[test]
    fn x_puts_back_the_default_and_a_failure_falls_back_after_a_while() {
        let mut s = settings(Session {
            gamescope: true,
            ..Default::default()
        });
        s.open_section(0);
        s.tick(
            Edges {
                down: true,
                ..Edges::default()
            },
            0.0,
        );
        assert_eq!(
            s.tick(
                Edges {
                    x: true,
                    ..Edges::default()
                },
                0.0
            ),
            Some(Ask::Apply {
                id: "video.scaler".into(),
                value: "auto".into()
            })
        );
        s.failed("video.scaler", 1.0);
        assert_eq!(s.sections[0].lines[1].state, State::Failed);
        s.tick(Edges::default(), 1.0 + FAILED_SECONDS);
        let line = &s.sections[0].lines[1];
        assert_eq!((line.state, line.picked), (State::Set, 1), "back to fit");
    }

    #[test]
    fn b_leaves_the_section() {
        let mut s = settings(Session {
            gamescope: true,
            ..Default::default()
        });
        s.open_section(1);
        assert_eq!(s.open, Some((1, 0)));
        assert_eq!(
            s.tick(
                Edges {
                    b: true,
                    ..Edges::default()
                },
                0.0
            ),
            Some(Ask::Leave)
        );
        assert_eq!(s.open, None);
        s.open_section(9);
        assert_eq!(s.open, None, "no such section");
    }
}
