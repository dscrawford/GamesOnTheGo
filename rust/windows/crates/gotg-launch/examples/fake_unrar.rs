//! UnRAR for tests/service.rs, on any OS: `x -idq -o+ -p- -ol- <first> <out>`
//! with volumes that are a zip cut in parts (`*.partN.rar`, joined in name
//! order), unpacked into <out>. Each run is a line in GOTG_TEST_UNRAR_LOG.
#![allow(clippy::unwrap_used)]

use std::fs;
use std::io::Write;
use std::path::Path;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    assert_eq!(&args[..5], ["x", "-idq", "-o+", "-p-", "-ol-"], "{args:?}");
    let (first, out) = (Path::new(&args[5]), Path::new(&args[6]));
    if let Some(log) = std::env::var_os("GOTG_TEST_UNRAR_LOG") {
        let mut f = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(log)
            .unwrap();
        writeln!(f, "{}", args.join(" ")).unwrap();
    }
    let mut parts: Vec<_> = fs::read_dir(first.parent().unwrap())
        .unwrap()
        .filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.to_string_lossy().contains(".part") && p.extension().is_some_and(|x| x == "rar"))
        .collect();
    parts.sort();
    let bytes: Vec<u8> = parts.iter().flat_map(|p| fs::read(p).unwrap()).collect();
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(bytes)).unwrap();
    zip.extract(out).unwrap();
}
