
#[cfg(test)]
mod scenarios {
    use super::*;
    const GAME: u32 = 0x8000_1234;
    const T: f64 = 10_000.0;
    fn screen(overlay: Option<(u32, u32)>, app: u32, _gfx: u32, _on_it: bool) -> Screen {
        let mut s = Screen { focused_app: Some(app), ..Screen::default() };
        if let Some((mode, _width)) = overlay {
            s.windows.note(7, Props { overlay: true, input_focus: mode != 0, opacity: u32::MAX, mapped: true });
        }
        s
    }
