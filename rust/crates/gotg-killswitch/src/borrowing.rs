//! A stream client's seats: a 360 clone per seat, which Moonlight tells from
//! the raw pads by id (docs/stream-controllers.md). Every seat is kept.

use serde_json::json;

#[derive(Debug, Clone, PartialEq)]
pub struct Borrowing {
    seats: u32,
    /// The identity to give back when the stream ends: the one the picker's daemon started with.
    restore: String,
}

impl Borrowing {
    pub fn new(seats: u32, restore: &str) -> Self {
        let restore = match restore {
            "mirror" | "danstick" | "xbox360" | "xbox360-numbered" => restore,
            _ => "mirror",
        };
        Self {
            seats,
            restore: restore.to_owned(),
        }
    }

    /// What a new connection is asked, in order.
    pub fn on_connect(&self) -> [String; 2] {
        [
            json!({"cmd": "identity", "mode": "xbox360"}).to_string(),
            json!({"cmd": "reserve", "players": self.seats}).to_string(),
        ]
    }

    /// The identity put back on the way out.
    pub fn give_back(&self) -> String {
        json!({"cmd": "identity", "mode": self.restore}).to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parsed(line: &str) -> serde_json::Value {
        serde_json::from_str(line).expect("json")
    }

    #[test]
    fn a_connection_asks_for_360_clones_and_a_clone_per_seat() {
        let [identity, reserve] = Borrowing::new(4, "mirror").on_connect();
        assert_eq!(parsed(&identity), json!({"cmd": "identity", "mode": "xbox360"}));
        assert_eq!(parsed(&reserve), json!({"cmd": "reserve", "players": 4}));
    }

    #[test]
    fn the_identity_given_back_is_the_one_it_started_with() {
        assert_eq!(
            parsed(&Borrowing::new(4, "danstick").give_back()),
            json!({"cmd": "identity", "mode": "danstick"})
        );
        assert_eq!(
            parsed(&Borrowing::new(4, "").give_back())["mode"],
            "mirror",
            "the picker's daemon is mirrored unless told otherwise"
        );
        assert_eq!(
            parsed(&Borrowing::new(4, "nonsense").give_back())["mode"],
            "mirror"
        );
    }
}
