//! Ryujinx's read-back: its screenshot (`AppHost.cs` `Renderer_ScreenCaptured`),
//! which is the frame the game queued times the resolution scale.

use std::time::{Duration, Instant};

/// Where Ryujinx saves screenshots, and its config.
#[derive(Debug, Clone, Copy)]
pub struct Shot<'a> {
    pub dir: &'a str,
    pub config: &'a str,
}

impl Shot<'_> {
    /// Takes one with `press` and measures it; the picture is then removed.
    pub fn take(&self, press: impl Fn() -> Result<(), String>, deadline: Instant) -> Option<u32> {
        use crate::settings_apply::{SHOT_AGAIN, pictures, png_size};
        let before = pictures(self.dir);
        press().ok()?;
        let mut pressed = Instant::now();
        while Instant::now() < deadline {
            // Ryujinx names a screenshot by the second: two in one are one file.
            if pressed.elapsed() > SHOT_AGAIN {
                pressed = Instant::now();
                press().ok()?;
            }
            if let Some(new) = pictures(self.dir).into_iter().find(|p| !before.contains(p))
                && let Some((_, h)) = png_size(&new)
            {
                std::fs::remove_file(&new).ok();
                return Some(scale(h, docked(self.config)));
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        None
    }
}

/// Ryujinx's `docked_mode`, its own default (docked) when it cannot be read.
pub fn docked(config: &str) -> bool {
    std::fs::read_to_string(config)
        .ok()
        .and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok())
        .and_then(|c| c.get("docked_mode").and_then(serde_json::Value::as_bool))
        .unwrap_or(true)
}

/// The resolution scale a screenshot `height` lines tall was taken at: a
/// game queues 1080 lines docked and 720 handheld, and Ryujinx scales them
/// (`Window.cs` `Present`); 0 when it is neither.
pub fn scale(height: u32, docked: bool) -> u32 {
    let bases: [u32; 2] = if docked { [1080, 720] } else { [720, 1080] };
    bases
        .iter()
        .find_map(|base| {
            height
                .is_multiple_of(*base)
                .then_some(height / base)
                .filter(|n| (1..=4).contains(n))
        })
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_screenshot_says_its_scale_docked_or_not() {
        // checks.settings-ryujinx's homebrew in Ryubing 1.3.3.
        assert_eq!(scale(720, false), 1);
        assert_eq!(scale(1440, false), 2);
        assert_eq!(scale(2160, false), 3);
        assert_eq!(scale(2880, false), 4);
        assert_eq!(scale(1080, true), 1);
        assert_eq!(scale(2160, true), 2, "1080 lines twice, not 720 three times");
        assert_eq!(scale(2880, true), 4, "a docked game that queues 720 lines");
        assert_eq!(scale(1000, true), 0);
    }

    #[test]
    fn docked_is_read_from_ryujinx_config() {
        let dir = std::env::temp_dir().join(format!("gotg-switch-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        let config = dir.join("Config.json");
        std::fs::write(&config, r#"{"docked_mode": false}"#).expect("write");
        assert!(!docked(&config.to_string_lossy()));
        std::fs::write(&config, r#"{"docked_mode": true}"#).expect("write");
        assert!(docked(&config.to_string_lossy()));
        assert!(
            docked(&dir.join("none").to_string_lossy()),
            "Ryujinx's own default"
        );
        std::fs::remove_dir_all(dir).ok();
    }

    #[test]
    fn a_screenshot_is_taken_measured_and_cleared_away() {
        let dir = std::env::temp_dir().join(format!("gotg-switch-shot-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        let config = dir.join("Config.json");
        std::fs::write(&config, r#"{"docked_mode": false}"#).expect("write");
        let shots = dir.join("screenshots");
        std::fs::create_dir_all(&shots).expect("dir");
        let png = shots.join("_2026-12-22_01-21-15.png");
        let mut header = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR".to_vec();
        header.extend(3840u32.to_be_bytes());
        header.extend(2160u32.to_be_bytes());
        let shot = Shot {
            dir: &shots.to_string_lossy(),
            config: &config.to_string_lossy(),
        };
        let press = || std::fs::write(&png, &header).map_err(|e| e.to_string());
        assert_eq!(shot.take(press, Instant::now() + Duration::from_secs(5)), Some(3));
        assert!(!png.exists(), "removed once read");
        std::fs::remove_dir_all(dir).ok();
    }
}
