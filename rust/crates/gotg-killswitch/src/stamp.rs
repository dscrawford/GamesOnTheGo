//! The time on each line the overlay says, so a log shows how long a hold
//! lasted. UTC, as danstick's log is, so the two line up. `say!` is the
//! overlay's `eprintln!`.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// `HH:MM:SS.mmmZ` of a time since the epoch.
pub fn clock(since_epoch: Duration) -> String {
    let s = since_epoch.as_secs() % 86_400;
    format!(
        "{:02}:{:02}:{:02}.{:03}Z",
        s / 3600,
        s / 60 % 60,
        s % 60,
        since_epoch.subsec_millis()
    )
}

pub fn now() -> String {
    clock(SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default())
}

/// One line on stderr: the time, then `gotg-killswitch: ` and the words.
#[macro_export]
macro_rules! say {
    ($($arg:tt)*) => {
        eprintln!("{} gotg-killswitch: {}", $crate::stamp::now(), format_args!($($arg)*))
    };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_time_reads_as_a_utc_clock() {
        assert_eq!(clock(Duration::ZERO), "00:00:00.000Z");
        // 04:13:54.120 UTC, the time of a line in danstick's log.
        assert_eq!(clock(Duration::from_millis(1_798_172_034_120)), "04:13:54.120Z");
        assert_eq!(clock(Duration::from_millis(86_399_999)), "23:59:59.999Z");
    }
}
