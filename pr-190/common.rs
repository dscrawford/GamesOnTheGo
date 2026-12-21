    // Raw X state per scenario: (name, overlay (mode, width) if any, app, gfx, focus on the overlay, seconds up)
    const SCENARIOS: [(&str, Option<(u32, u32)>, u32, u32, bool, f64); 6] = [
        ("toast over the game (400 px, no input)", Some((0, 400)), GAME, GAME, false, 3.0),
        ("toast, Steam kept focused on it", Some((0, 400)), STEAM_APP, STEAM_APP, true, 3.0),
        ("touchable toast / touch keyboard (mode 2)", Some((2, 400)), STEAM_APP, GAME, false, 3.0),
        ("focus flick to 769, 200 ms", Some((1, 1280)), STEAM_APP, GAME, false, 0.2),
        ("Quick Access Menu (full width, mode 1)", Some((1, 1280)), STEAM_APP, GAME, false, 3.0),
        ("Steam button (Steam's app on screen)", None, STEAM_APP, STEAM_APP, false, 3.0),
    ];

    #[test]
    #[ignore]
    fn print_scenarios() {
        for (name, overlay, app, gfx, on_it, up) in SCENARIOS {
            let mut gate = Gate::new(T, HOLD_SECONDS);
            gate.step(screen(None, GAME, GAME, false).reading(), false, T + 1.0);
            let mut held = false;
            let mut t = T + 2.0;
            while t < T + 2.0 + up {
                if let Say::Hold(..) = gate.step(screen(overlay, app, gfx, on_it).reading(), false, t) {
                    held = true;
                }
                t += 0.05;
            }
            gate.step(screen(None, GAME, GAME, false).reading(), false, t);
            println!("ROW|{name}|{}", if held { "HOLDS the pads" } else { "no hold" });
        }
    }
