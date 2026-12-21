//! A stream host's seats in the client's order: Sunshine names each pad by the
//! client's seat (`Sunshine P2 ...`, sunshine-client-seat.patch), and the relay
//! moves a pad that arrived out of turn into that seat.

use crate::events::Seat;

/// The client's seat a stream host's pad says it is, if it says.
pub fn client_seat(name: &str) -> Option<i32> {
    let rest = name.strip_prefix("Sunshine P")?;
    let digits: String = rest.chars().take_while(char::is_ascii_digit).collect();
    let seat = digits.parse().ok().filter(|seat| *seat >= 1)?;
    rest[digits.len()..].starts_with(' ').then_some(seat)
}

/// The first `move` that puts a pad in its client's seat; danstick swaps seats.
pub fn next_move(seated: &[Seat]) -> Option<(i32, i32)> {
    seated.iter().find_map(|seat| {
        let wanted = client_seat(&seat.name)?;
        (wanted != seat.player).then_some((seat.player, wanted))
    })
}

/// Who sits where, by node, and the move last asked for there.
type Asked = (Vec<(i32, String)>, (i32, i32));

/// Asks for each move once per arrangement of the seats, so a refused one is not repeated.
#[derive(Debug, Default)]
pub struct Ordering {
    asked: Option<Asked>,
}

impl Ordering {
    /// The `move` line due for these seats, if one is.
    pub fn due(&mut self, seated: &[Seat]) -> Option<String> {
        let wanted = next_move(seated)?;
        let arrangement: Vec<(i32, String)> = seated
            .iter()
            .map(|seat| (seat.player, seat.node.clone()))
            .collect();
        if self.asked.as_ref() == Some(&(arrangement.clone(), wanted)) {
            return None;
        }
        self.asked = Some((arrangement, wanted));
        Some(serde_json::json!({"cmd": "move", "player": wanted.0, "to": wanted.1}).to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seat(player: i32, node: &str, name: &str) -> Seat {
        Seat {
            node: node.into(),
            name: name.into(),
            player,
            mapped: true,
        }
    }

    #[test]
    fn a_sunshine_pad_names_its_clients_seat() {
        assert_eq!(client_seat("Sunshine P2 X-Box One (virtual) pad"), Some(2));
        assert_eq!(client_seat("Sunshine P12 DualSense"), Some(12));
        assert_eq!(
            client_seat("Sunshine X-Box One (virtual) pad"),
            None,
            "an unpatched Sunshine"
        );
        assert_eq!(client_seat("Sunshine P0 pad"), None);
        assert_eq!(client_seat("Sunshine P2pad"), None);
        assert_eq!(client_seat("Xbox Wireless Controller"), None);
    }

    #[test]
    fn a_pad_that_arrived_out_of_turn_is_moved_to_its_clients_seat() {
        let seated = [
            seat(1, "event9", "Sunshine P2 pad"),
            seat(2, "event10", "Sunshine P1 pad"),
        ];
        assert_eq!(next_move(&seated), Some((1, 2)));
        let swapped = [
            seat(1, "event10", "Sunshine P1 pad"),
            seat(2, "event9", "Sunshine P2 pad"),
        ];
        assert_eq!(next_move(&swapped), None, "in order: nothing to move");
    }

    #[test]
    fn pads_that_name_no_seat_are_left_where_they_are() {
        let seated = [
            seat(1, "event9", "Sunshine X-Box One pad"),
            seat(2, "event3", "8BitDo"),
        ];
        assert_eq!(next_move(&seated), None);
    }

    #[test]
    fn a_move_is_asked_once_until_the_seats_change() {
        let mut ordering = Ordering::default();
        let seated = [seat(1, "event9", "Sunshine P3 pad")];
        assert_eq!(
            ordering.due(&seated).as_deref(),
            Some(r#"{"cmd":"move","player":1,"to":3}"#)
        );
        assert_eq!(
            ordering.due(&seated),
            None,
            "refused or not yet landed: not asked again"
        );
        let other = [seat(1, "event11", "Sunshine P3 pad")];
        assert!(
            ordering.due(&other).is_some(),
            "a new pad in the seat is asked for again"
        );
    }
}
