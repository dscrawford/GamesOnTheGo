use std::collections::BTreeMap;
use danstick_core::sdl::{mapping_line, mapping_line_over, AxisSpan};
use danstick_core::{Binding, Control};

#[test]
fn print_lines() {
    let mut b = BTreeMap::new();
    b.insert(Control::LeftTrigger, Binding::axis(2, 1));
    b.insert(Control::RightTrigger, Binding::axis(5, 1));
    b.insert(Control::LeftStickLeft, Binding::axis(0, -1));
    b.insert(Control::LeftStickRight, Binding::axis(0, 1));
    let mut s = BTreeMap::new();
    for c in [0x00u16, 0x01, 0x03, 0x04] { s.insert(c, AxisSpan::new(-32768, 32767, 0)); }
    for c in [0x02u16, 0x05] { s.insert(c, AxisSpan::new(0, 255, 0)); }
    for c in [0x10u16, 0x11] { s.insert(c, AxisSpan::new(-1, 1, 0)); }
    let g = "030000005e040000130b000001000000";
    println!("BEFORE {}", mapping_line(g, "danstick Player 1", &b, "Linux", None));
    println!("AFTER {}", mapping_line_over(g, "danstick Player 1", &b, "Linux", None, Some(&s)));
}
