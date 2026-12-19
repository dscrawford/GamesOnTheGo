//! A KDE host's own display for a streamed game: a KWin virtual output,
//! asked for the way krfb does (`stream_virtual_output`), held for as long as
//! this process lives (docs/streaming-per-game.md, §1 and card 12).

/// What the command line asks for.
#[derive(Debug, PartialEq, Eq)]
pub enum Command {
    /// Exit 0 when KWin offers this program the screencast protocol.
    Check,
    /// Make `Virtual-<name>` at this size and hold it until killed.
    Hold { name: String, width: u32, height: u32 },
}

pub const USAGE: &str = "usage: gotg-kwin-output check | hold <name> <width>x<height>";

/// The name KWin gives the output it makes for `name`, which Sunshine's
/// `output_name` and `kscreen-doctor` both use (E4: `gotg` -> `Virtual-gotg`).
pub fn output_name(name: &str) -> String {
    format!("Virtual-{name}")
}

/// The same characters a sway output's name may have in the client
/// (`stream_valid_output`), short enough to stay one word everywhere.
pub fn valid_name(name: &str) -> bool {
    (1..=32).contains(&name.len())
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// `1280x800`; each side within what a Moonlight client asks for.
pub fn parse_size(size: &str) -> Option<(u32, u32)> {
    let (w, h) = size.split_once('x')?;
    let (w, h): (u32, u32) = (w.parse().ok()?, h.parse().ok()?);
    let fits = |n: u32| (320..=7680).contains(&n);
    (fits(w) && fits(h)).then_some((w, h))
}

pub fn parse(args: &[String]) -> Result<Command, String> {
    match args {
        [cmd] if cmd == "check" => Ok(Command::Check),
        [cmd, name, size] if cmd == "hold" => {
            if !valid_name(name) {
                return Err(format!("not an output name: {name}"));
            }
            let (width, height) = parse_size(size).ok_or_else(|| format!("not a size: {size}"))?;
            Ok(Command::Hold {
                name: name.clone(),
                width,
                height,
            })
        }
        _ => Err(USAGE.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(words: &[&str]) -> Vec<String> {
        words.iter().map(|w| w.to_string()).collect()
    }

    #[test]
    fn holds_a_named_output_at_a_size() {
        assert_eq!(
            parse(&args(&["hold", "gotg", "1280x800"])),
            Ok(Command::Hold {
                name: "gotg".into(),
                width: 1280,
                height: 800
            })
        );
        assert_eq!(parse(&args(&["check"])), Ok(Command::Check));
    }

    #[test]
    fn refuses_what_kwin_or_sunshine_could_not_name() {
        assert!(parse(&args(&["hold", "go tg", "1280x800"])).is_err());
        assert!(parse(&args(&["hold", "", "1280x800"])).is_err());
        assert!(parse(&args(&["hold", "gotg", "1280"])).is_err());
        assert!(parse(&args(&["hold", "gotg", "0x0"])).is_err());
        assert!(parse(&args(&["hold", "gotg", "99999x800"])).is_err());
        assert!(parse(&args(&[])).is_err());
    }

    #[test]
    fn kwin_prefixes_the_name() {
        assert_eq!(output_name("gotg"), "Virtual-gotg");
    }
}
