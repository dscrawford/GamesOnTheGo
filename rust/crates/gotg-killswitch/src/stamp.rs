//! The time on each line the overlay says, so a log shows how long a hold
//! lasted. `say!` is the overlay's `eprintln!`.

use std::time::{SystemTime, UNIX_EPOCH};

/// `HH:MM:SS.mmm` of a time of day.
pub fn clock(seconds_of_day: u32, millis: u32) -> String {
    let s = seconds_of_day % 86_400;
    format!(
        "{:02}:{:02}:{:02}.{:03}",
        s / 3600,
        s / 60 % 60,
        s % 60,
        millis % 1000
    )
}

/// The local time now; UTC when the zone cannot be read.
pub fn now() -> String {
    let since = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let secs = since.as_secs() as libc::time_t;
    // SAFETY: localtime_r writes only the tm it is given.
    let local = unsafe {
        let mut tm: libc::tm = std::mem::zeroed();
        (!libc::localtime_r(&secs, &mut tm).is_null())
            .then(|| (tm.tm_hour * 3600 + tm.tm_min * 60 + tm.tm_sec) as u32)
    };
    let of_day = local.unwrap_or((since.as_secs() % 86_400) as u32);
    clock(of_day, since.subsec_millis())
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
    fn a_time_of_day_reads_as_a_clock() {
        assert_eq!(clock(0, 0), "00:00:00.000");
        assert_eq!(clock(18 * 3600 + 17 * 60 + 3, 412), "18:17:03.412");
        assert_eq!(clock(86_399, 999), "23:59:59.999");
        assert_eq!(clock(86_400 + 61, 5), "00:01:01.005", "a day wraps");
    }

    #[test]
    fn now_is_a_clock() {
        let now = now();
        assert_eq!(now.len(), 12, "{now}");
        assert_eq!(&now[2..3], ":");
        assert_eq!(&now[8..9], ".");
    }
}
