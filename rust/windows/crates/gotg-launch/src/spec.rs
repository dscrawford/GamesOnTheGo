//! `spec.json`: the library spec with its `windows` section (docs/windows.md).
//! Everything is checked here, actions included, so a launch that starts
//! applying a bundle has already proven it can apply all of it.

use std::collections::BTreeMap;
use std::path::Path;

use serde::Deserialize;
use serde_json::Value;

use crate::validate;

/// The `windows` section this gotg.exe reads: 2 is the shared tool store.
pub const WINDOWS_VERSION: u32 = 2;

#[derive(Debug, Clone, Deserialize)]
pub struct Spec {
    pub version: u32,
    #[serde(default)]
    pub server: String,
    #[serde(default)]
    pub files_urls: Vec<String>,
    pub attr: String,
    #[serde(default)]
    pub variant: String,
    /// The library output, `platform.id[.variant]`: what the server files its
    /// Windows build under and what `gotg play` names.
    #[serde(default)]
    pub output: String,
    pub game: Game,
    pub windows: Windows,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Game {
    pub id: String,
    pub platform: String,
    #[serde(default)]
    pub handler: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub files: Vec<Member>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Member {
    pub name: String,
    #[serde(default)]
    pub size_bytes: Option<u64>,
    #[serde(default)]
    pub sha256: Option<String>,
    #[serde(default)]
    pub mtime: Option<u64>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Keys {
    pub into: String,
    #[serde(default)]
    pub files: Vec<String>,
    /// The platform whose server directory holds them, when not the game's.
    #[serde(default)]
    pub platform: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Firmware {
    pub into: String,
    pub file: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Windows {
    pub version: u32,
    pub name: String,
    #[serde(default)]
    pub title: Option<String>,
    /// Rendered: `{emulator}/ares.exe`, `{tool:vodka}/vodka.exe`.
    pub exe: String,
    /// What the game runs from, fetched once into the shared tool store.
    #[serde(default)]
    pub tools: Vec<crate::tools::Tool>,
    /// The tool `{emulator}` names.
    #[serde(default)]
    pub emulator: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub fullscreen_flag: Option<String>,
    #[serde(default)]
    pub env: BTreeMap<String, String>,
    /// A path under `{state}` and the file's text, seeded when absent.
    #[serde(default)]
    pub config_files: BTreeMap<String, String>,
    #[serde(default, deserialize_with = "actions")]
    pub actions: Vec<Action>,
    #[serde(default)]
    pub saves: Vec<String>,
    /// What rides along with the saves (Linux's saveSettings).
    #[serde(default)]
    pub settings: Vec<String>,
    #[serde(default)]
    pub excludes: Vec<String>,
    /// The environment whose save set this one plays (Linux's savesOf):
    /// synced under that name, from that environment's `{state}`, `{saves}`.
    #[serde(default)]
    pub saves_of: Option<String>,
    #[serde(default)]
    pub states: Option<Value>,
    #[serde(default)]
    pub saves_dirs: Vec<String>,
    #[serde(default)]
    pub keys: Option<Keys>,
    #[serde(default)]
    pub firmware: Option<Firmware>,
    /// Where the exe starts, rendered (relative: under `{state}`).
    #[serde(default = "default_cwd")]
    pub cwd: String,
    #[serde(default)]
    pub first_run: Option<FirstRun>,
    /// A game downloaded as a zip is unpacked, and `{target}` is the member
    /// matching this; the Linux client's `unzip` override and recipe.
    #[serde(default)]
    pub unpack: Option<Unpack>,
}

/// `{"target": "*.z64"}`: a file-name glob (`*`, `?`; case-insensitive).
#[derive(Debug, Clone, Deserialize)]
pub struct Unpack {
    pub target: String,
}

fn default_cwd() -> String {
    "{state}".into()
}

/// Arguments for a first run only (docs/windows.md, "Working directory and
/// first run"): for a port handed its ROM once, to extract, and never again.
#[derive(Debug, Clone, Deserialize)]
pub struct FirstRun {
    #[serde(default)]
    pub unless_exists: Vec<String>,
    #[serde(default)]
    pub stamp: Option<Stamp>,
    #[serde(default)]
    pub args: Vec<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Stamp {
    pub file: String,
    pub value: String,
}

/// One every-launch edit (docs/windows.md, "Actions"). Paths may hold
/// placeholders; a relative one is under `{state}`, except `copy.from`, which
/// is under `{bundle}`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    Ini {
        file: String,
        section: String,
        key: String,
        value: String,
    },
    Mkdir {
        path: String,
    },
    Copy {
        from: String,
        to: String,
        once: bool,
    },
}

fn actions<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Vec<Action>, D::Error> {
    let raw: Vec<Value> = Vec::deserialize(d)?;
    raw.iter()
        .enumerate()
        .map(|(i, v)| parse_action(v).map_err(|e| format!("action {}: {e}", i + 1)))
        .collect::<Result<_, _>>()
        .map_err(serde::de::Error::custom)
}

fn field(obj: &serde_json::Map<String, Value>, kind: &str, name: &str) -> Result<String, String> {
    match obj.get(name) {
        Some(Value::String(s)) => Ok(s.clone()),
        // A number or boolean in an ini value is what the Nix side writes for
        // `value = 1;`; it means the text.
        Some(Value::Number(n)) => Ok(n.to_string()),
        Some(Value::Bool(b)) => Ok(if *b { "True" } else { "False" }.to_string()),
        Some(_) => Err(format!("{kind}.{name} is not a string")),
        None => Err(format!("{kind} has no {name}")),
    }
}

pub fn parse_action(v: &Value) -> Result<Action, String> {
    let obj = v.as_object().ok_or("not an object")?;
    if obj.len() != 1 {
        return Err(format!(
            "an action is an object with one key, this has {}",
            obj.len()
        ));
    }
    let (kind, body) = obj.iter().next().ok_or("empty action")?;
    let body = body.as_object().ok_or_else(|| format!("{kind}: not an object"))?;
    let known: &[&str] = match kind.as_str() {
        "ini" => &["file", "section", "key", "value"],
        "mkdir" => &["path"],
        "copy" => &["from", "to", "once"],
        other => {
            return Err(format!(
                "unknown action '{other}' (this gotg.exe knows ini, mkdir, copy; \
                 the bundle needs a newer gotg.exe)"
            ));
        }
    };
    if let Some(extra) = body.keys().find(|k| !known.contains(&k.as_str())) {
        return Err(format!("{kind}: unknown field '{extra}'"));
    }
    Ok(match kind.as_str() {
        "ini" => Action::Ini {
            file: field(body, kind, "file")?,
            section: field(body, kind, "section")?,
            key: field(body, kind, "key")?,
            value: field(body, kind, "value")?,
        },
        "mkdir" => Action::Mkdir {
            path: field(body, kind, "path")?,
        },
        _ => Action::Copy {
            from: field(body, kind, "from")?,
            to: field(body, kind, "to")?,
            once: match body.get("once") {
                None | Some(Value::Null) => false,
                Some(Value::Bool(b)) => *b,
                Some(_) => return Err("copy.once is not a boolean".into()),
            },
        },
    })
}

impl Spec {
    pub fn parse(text: &str) -> Result<Spec, String> {
        let spec: Spec = serde_json::from_str(text).map_err(|e| {
            if e.to_string().contains("missing field `windows`") {
                "this spec has no \"windows\" section: it is a Linux spec, not a Windows bundle's".to_string()
            } else {
                e.to_string()
            }
        })?;
        spec.check()?;
        Ok(spec)
    }

    pub fn load(path: &Path) -> Result<Spec, String> {
        let text = std::fs::read_to_string(path)
            .map_err(|e| format!("cannot read the spec at {}: {e}", path.display()))?;
        Spec::parse(&text).map_err(|e| format!("{}: {e}", path.display()))
    }

    fn check(&self) -> Result<(), String> {
        if self.version != 1 {
            return Err(format!("not a version 1 spec (version {})", self.version));
        }
        let w = &self.windows;
        if w.version != WINDOWS_VERSION {
            return Err(format!(
                "windows section version {} (this gotg.exe reads {WINDOWS_VERSION}; the game needs a newer gotg.exe)",
                w.version
            ));
        }
        validate::attr(&self.attr)?;
        validate::output(&self.output)?;
        validate::id(&self.game.id)?;
        validate::platform(&self.game.platform)?;
        if !self.variant.is_empty()
            && !self.variant.bytes().enumerate().all(|(i, c)| {
                c.is_ascii_lowercase() || c.is_ascii_digit() || (i > 0 && (c == b'_' || c == b'-'))
            })
        {
            return Err(format!("invalid variant name: {}", self.variant));
        }
        for m in &self.game.files {
            validate::filename(&m.name)?;
            if let Some(sha) = &m.sha256
                && !(sha.len() == 64
                    && sha
                        .bytes()
                        .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()))
            {
                return Err(format!("invalid sha256 in catalog for {}", m.name));
            }
        }
        // The state directory is named for it.
        validate::filename(&w.name)?;
        if w.name.contains('/') {
            return Err(format!("invalid environment name: {}", w.name));
        }
        crate::tools::check(&w.tools)?;
        let named = |n: &str| w.tools.iter().any(|t| t.name == n);
        if !named(&w.emulator) {
            return Err(format!("emulator names no tool of this spec: {:?}", w.emulator));
        }
        let rest = match w.exe.strip_prefix("{emulator}/") {
            Some(r) => r,
            None => w
                .exe
                .strip_prefix("{tool:")
                .and_then(|r| r.split_once("}/"))
                .filter(|(n, _)| named(n))
                .map(|(_, r)| r)
                .ok_or_else(|| format!("exe must be under {{emulator}} or a {{tool:...}}: {}", w.exe))?,
        };
        validate::relative("exe", rest)?;
        for rel in w.config_files.keys() {
            validate::relative("config_files", rel)?;
        }
        if let Some(of) = &w.saves_of {
            validate::filename(of)?;
            if of.contains('/') || !of.starts_with("env-") {
                return Err(format!("invalid saves_of: {of}"));
            }
        }
        for d in &w.saves_dirs {
            validate::relative("saves_dirs", d)?;
        }
        if let Some(k) = &w.keys {
            validate::relative("keys.into", &k.into)?;
            if let Some(p) = &k.platform {
                validate::platform(p)?;
            }
        }
        if let Some(f) = &w.firmware {
            validate::relative("firmware.into", &f.into)?;
            if f.file.contains('/') {
                return Err(format!("firmware.file is a name, not a path: {}", f.file));
            }
            validate::filename(&f.file)?;
        }
        if let Some(u) = &w.unpack
            && (u.target.is_empty() || u.target.contains(['/', '\\']))
        {
            return Err("unpack.target must be a file name glob".into());
        }
        if let Some(fr) = &w.first_run
            && fr.unless_exists.is_empty()
        {
            // None of nothing exists: every launch would be a first run.
            return Err("first_run.unless_exists is empty".into());
        }
        for k in w.env.keys() {
            if k.is_empty() || k.contains('=') || k.contains('\0') {
                return Err(format!("invalid environment variable name: {k:?}"));
            }
        }
        Ok(())
    }

    /// The save set's name: savesOf's, else this environment's.
    pub fn saves_env(&self) -> &str {
        self.windows.saves_of.as_deref().unwrap_or(&self.windows.name)
    }

    /// What the person sees: the facet's title, the catalog's, or the id.
    pub fn title(&self) -> &str {
        if !self.game.title.is_empty() {
            &self.game.title
        } else if let Some(t) = self.windows.title.as_deref().filter(|t| !t.is_empty()) {
            t
        } else {
            &self.game.id
        }
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use serde_json::json;

    pub fn sample() -> Value {
        json!({
            "version": 1,
            "server": "https://gotg.example",
            "files_urls": ["https://files.example"],
            "attr": "env-n64",
            "variant": "",
            "output": "n64.usa.donkey_kong_64",
            "game": {
                "id": "usa.donkey_kong_64", "platform": "n64", "handler": "single_file",
                "title": "Donkey Kong 64",
                "files": [{"name": "Donkey Kong 64 (USA).z64", "size_bytes": 3, "sha256": null}]
            },
            "windows": {
                "version": 2, "name": "env-n64", "exe": "{emulator}/ares.exe", "emulator": "ares",
                "tools": [{"name": "ares", "version": "148", "kind": "zip", "sha256": "ab".repeat(32), "size": 3}],
                "args": ["{fullscreen}", "--setting", "Paths/Saves={state}/saves/", "{target}"],
                "fullscreen_flag": "--fullscreen",
                "env": {},
                "config_files": {"Ares/settings.bml": "seed"},
                "actions": [{"ini": {"file": "{state}/a.ini", "section": "Core", "key": "K", "value": "V"}}],
                "saves": ["saves/**"], "excludes": [], "states": null, "saves_of": null,
                "saves_dirs": ["saves"], "keys": null, "firmware": null,
                "native_port": false, "game_version_min": null, "game_version_max": null
            }
        })
    }

    #[test]
    fn parses_the_documented_shape() {
        let spec = Spec::parse(&sample().to_string()).expect("parse");
        assert_eq!(spec.windows.exe, "{emulator}/ares.exe");
        assert_eq!(spec.saves_env(), "env-n64");
        assert_eq!(spec.windows.actions.len(), 1);
        assert_eq!(spec.title(), "Donkey Kong 64");
        assert_eq!(spec.game.files[0].size_bytes, Some(3));
    }

    #[test]
    fn a_linux_spec_is_named_as_one() {
        let mut v = sample();
        v.as_object_mut().map(|o| o.remove("windows"));
        let err = Spec::parse(&v.to_string()).expect_err("should fail");
        assert!(err.contains("no \"windows\" section"), "{err}");
    }

    #[test]
    fn unknown_action_is_an_error() {
        let mut v = sample();
        v["windows"]["actions"] = json!([{"mkdir": {"path": "x"}}, {"registry": {"key": "x"}}]);
        let err = Spec::parse(&v.to_string()).expect_err("should fail");
        assert!(
            err.contains("action 2") && err.contains("unknown action 'registry'"),
            "{err}"
        );
    }

    #[test]
    fn actions_parse() {
        assert_eq!(
            parse_action(&json!({"copy": {"from": "config/a", "to": "{state}/a", "once": true}})),
            Ok(Action::Copy {
                from: "config/a".into(),
                to: "{state}/a".into(),
                once: true
            })
        );
        assert_eq!(
            parse_action(&json!({"ini": {"file": "f", "section": "S", "key": "k", "value": false}})),
            Ok(Action::Ini {
                file: "f".into(),
                section: "S".into(),
                key: "k".into(),
                value: "False".into()
            })
        );
        assert!(parse_action(&json!({"mkdir": {"path": "a"}, "copy": {}})).is_err());
        assert!(parse_action(&json!({"mkdir": {"path": "a", "mode": 7}})).is_err());
        assert!(parse_action(&json!({"ini": {"file": "f"}})).is_err());
    }

    #[test]
    fn hostile_paths_are_refused() {
        for (ptr, bad) in [
            ("/windows/exe", json!("{emulator}/../evil.exe")),
            ("/windows/exe", json!("C:/evil.exe")),
            ("/windows/exe", json!("emulator/ares.exe")),
            ("/windows/exe", json!("{tool:nope}/x.exe")),
            ("/windows/emulator", json!("nope")),
            ("/windows/saves_of", json!("../env-x")),
            ("/windows/saves_dirs", json!(["../x"])),
            ("/game/id", json!("../x")),
            ("/game/platform", json!("..")),
            ("/windows/name", json!("a/b")),
        ] {
            let mut v = sample();
            *v.pointer_mut(ptr).expect("pointer") = bad;
            assert!(Spec::parse(&v.to_string()).is_err(), "{ptr} accepted");
        }
        let mut v = sample();
        v["windows"]["config_files"] = json!({"../x": "text"});
        assert!(Spec::parse(&v.to_string()).is_err());
    }

    #[test]
    fn a_newer_windows_section_is_refused() {
        let mut v = sample();
        v["windows"]["version"] = json!(3);
        assert!(
            Spec::parse(&v.to_string())
                .expect_err("should fail")
                .contains("newer gotg.exe")
        );
    }

    #[test]
    fn a_tool_exe_and_saves_of() {
        let mut v = sample();
        v["windows"]["exe"] = json!("{tool:ares}/ares.exe");
        v["windows"]["saves_of"] = json!("env-n64-other");
        let spec = Spec::parse(&v.to_string()).expect("parse");
        assert_eq!(spec.saves_env(), "env-n64-other");
    }

    #[test]
    fn cwd_and_first_run() {
        let spec = Spec::parse(&sample().to_string()).expect("parse");
        assert_eq!(spec.windows.cwd, "{state}");
        assert!(spec.windows.first_run.is_none());
        let mut v = sample();
        v["windows"]["cwd"] = json!("{state}/data/soh");
        v["windows"]["first_run"] = json!({"unless_exists": ["{state}/data/soh/oot.o2r"],
            "stamp": {"file": "{state}/data/soh/.gotg-archive-version", "value": "9.3.0"},
            "args": ["{target}"]});
        let spec = Spec::parse(&v.to_string()).expect("parse");
        assert_eq!(spec.windows.cwd, "{state}/data/soh");
        let fr = spec.windows.first_run.expect("first_run");
        assert_eq!(fr.args, vec!["{target}".to_string()]);
        assert_eq!(fr.stamp.map(|s| s.value).as_deref(), Some("9.3.0"));
        v["windows"]["first_run"] = json!(null);
        assert!(
            Spec::parse(&v.to_string())
                .expect("parse")
                .windows
                .first_run
                .is_none()
        );
        v["windows"]["first_run"] = json!({"unless_exists": [], "stamp": null, "args": []});
        assert!(Spec::parse(&v.to_string()).is_err());
    }
}
