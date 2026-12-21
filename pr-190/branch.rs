
#[cfg(test)]
mod scenarios {
    use super::*;
    const GAME: u32 = 0x8000_1234;
    const T: f64 = 10_000.0;
    fn screen(overlay: Option<(u32, u32)>, app: u32, gfx: u32, on_it: bool) -> Screen {
        let mut s = Screen {
            root_width: Some(1280),
            focused_app: Some(app),
            focused_gfx: Some(gfx),
            focused_window: on_it.then_some(7),
            ..Screen::default()
        };
        if let Some((mode, width)) = overlay {
            s.windows.note(7, Props { overlay: true, input_focus: mode, opacity: u32::MAX, width, mapped: true });
        }
        s
    }
