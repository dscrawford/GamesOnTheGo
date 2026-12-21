//! What a stream client sends the host: each seated pad's clone, by seat.
//!
//! Moonlight sends every gamepad it can open, and the host makes each one a
//! player. `gotg stream play` shows it only the clones named here
//! (docs/stream-controllers.md), so a reserved clone with nobody in its seat,
//! Steam's copies and the raw pads are never players on the host.

use serde_json::{json, Map, Value};

/// One seat on the air: its clone's node and the pad in it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sent {
    pub seat: u32,
    /// The clone, `/dev/input/eventN`.
    pub clone: String,
    /// What the pad in the seat calls itself.
    pub pad: String,
}

/// The seats a `state` line has on the air, in seat order; None for any other line.
pub fn sending(line: &[u8]) -> Option<Vec<Sent>> {
    let Value::Object(root) = serde_json::from_slice(line).ok()? else {
        return None;
    };
    if root.get("event").and_then(Value::as_str) != Some("state") {
        return None;
    }
    let clones: Vec<(u32, String)> = objects(&root, "reserved")
        .filter_map(|seat| Some((seat_of(seat)?, node_of(seat)?)))
        .collect();
    let mut sent: Vec<Sent> = objects(&root, "players")
        // The keyboard's seat has no clone; a seat not yet published has nothing on it.
        .filter(|seat| !flag(seat, "keyboard") && seat.get("published").and_then(Value::as_bool) != Some(false))
        .filter_map(|seat| {
            let player = seat_of(seat)?;
            let (_, clone) = clones.iter().find(|(reserved, _)| *reserved == player)?;
            Some(Sent {
                seat: player,
                clone: clone.clone(),
                pad: printable(seat.get("name").and_then(Value::as_str).unwrap_or_default()),
            })
        })
        .collect();
    sent.sort_by_key(|sent| sent.seat);
    sent.dedup_by_key(|sent| sent.seat);
    Some(sent)
}

/// The file `gotg stream play` reads.
pub fn to_json(sent: &[Sent]) -> String {
    Value::Array(
        sent.iter()
            .map(|sent| json!({"seat": sent.seat, "clone": sent.clone, "pad": sent.pad}))
            .collect(),
    )
    .to_string()
}

fn objects<'a>(root: &'a Map<String, Value>, field: &str) -> impl Iterator<Item = &'a Map<String, Value>> {
    root.get(field)
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_object)
        .take(16)
}

fn seat_of(object: &Map<String, Value>) -> Option<u32> {
    match object.get("player").and_then(Value::as_u64) {
        Some(player @ 1..=16) => Some(player as u32),
        _ => None,
    }
}

/// A clone's node, only as `/dev/input/eventN` (danstick says `eventN` or the whole path).
fn node_of(object: &Map<String, Value>) -> Option<String> {
    let node = object.get("node").and_then(Value::as_str)?;
    let name = node.strip_prefix("/dev/input/").unwrap_or(node);
    let number = name.strip_prefix("event")?;
    (!number.is_empty() && number.len() <= 6 && number.bytes().all(|b| b.is_ascii_digit()))
        .then(|| format!("/dev/input/{name}"))
}

fn flag(object: &Map<String, Value>, field: &str) -> bool {
    object.get(field).and_then(Value::as_bool).unwrap_or(false)
}

fn printable(name: &str) -> String {
    name.chars().filter(|c| !c.is_control()).take(64).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sent(line: &str) -> Vec<Sent> {
        sending(line.as_bytes()).expect("a state")
    }

    /// The docked Deck of 2026-12-21: four reserved clones, the Deck alone seated.
    const ONE_DECK: &str = r#"{"event":"state","slots":4,
        "players":[{"player":1,"name":"Microsoft X-Box 360 pad 0","node":"event5","published":true}],
        "reserved":[{"player":1,"node":"/dev/input/event20","name":"danstick Player 1","guid":"g1"},
                    {"player":2,"node":"/dev/input/event21","name":"danstick Player 2","guid":"g2"},
                    {"player":3,"node":"/dev/input/event22","name":"danstick Player 3","guid":"g3"},
                    {"player":4,"node":"/dev/input/event23","name":"danstick Player 4","guid":"g4"}]}"#;

    #[test]
    fn one_seated_deck_is_one_pad_sent() {
        assert_eq!(
            sent(ONE_DECK),
            vec![Sent {
                seat: 1,
                clone: "/dev/input/event20".into(),
                pad: "Microsoft X-Box 360 pad 0".into()
            }],
            "an empty seat's clone became a host player"
        );
    }

    #[test]
    fn seats_are_sent_in_seat_order_with_their_gaps() {
        let line = r#"{"event":"state","players":[
            {"player":3,"name":"8BitDo Ultimate 2 Wireless","node":"event10"},
            {"player":1,"name":"Steam Deck","node":"event5"}],
            "reserved":[{"player":1,"node":"event20"},{"player":2,"node":"event21"},{"player":3,"node":"event22"}]}"#;
        let seats: Vec<(u32, String)> = sent(line).into_iter().map(|s| (s.seat, s.clone)).collect();
        assert_eq!(
            seats,
            vec![(1, "/dev/input/event20".into()), (3, "/dev/input/event22".into())]
        );
    }

    #[test]
    fn the_keyboard_and_an_unpublished_seat_send_nothing() {
        let line = r#"{"event":"state","players":[
            {"player":1,"name":"Keyboard","keyboard":true},
            {"player":2,"name":"Pad","node":"event9","published":false}],
            "reserved":[{"player":1,"node":"event20"},{"player":2,"node":"event21"}]}"#;
        assert!(sent(line).is_empty());
    }

    #[test]
    fn a_seat_with_no_clone_of_its_own_is_not_sent() {
        let line = r#"{"event":"state","players":[{"player":2,"name":"Pad","node":"event9"}],"reserved":[]}"#;
        assert!(sent(line).is_empty(), "a seat without a reserved clone has nothing Moonlight can be shown");
    }

    #[test]
    fn a_node_that_is_not_an_event_node_is_refused() {
        let line = r#"{"event":"state","players":[{"player":1,"name":"Pad"},{"player":2,"name":"Pad"}],
            "reserved":[{"player":1,"node":"/dev/input/../../etc/passwd"},{"player":2,"node":"js0"}]}"#;
        assert!(sent(line).is_empty());
    }

    #[test]
    fn other_lines_are_not_states() {
        assert_eq!(sending(br#"{"event":"progress","frac":0.5}"#), None);
        assert_eq!(sending(b"not json"), None);
    }

    #[test]
    fn the_file_names_each_seat_its_clone_and_its_pad() {
        let file: Value = serde_json::from_str(&to_json(&sent(ONE_DECK))).expect("json");
        assert_eq!(
            file,
            json!([{"seat": 1, "clone": "/dev/input/event20", "pad": "Microsoft X-Box 360 pad 0"}])
        );
    }
}
