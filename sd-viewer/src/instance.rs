//! One window for each signed-in person: the first start listens, every later start hands its link over and ends.

use std::{
    collections::hash_map::RandomState,
    fs,
    hash::{BuildHasher, Hasher},
    io::{self, BufRead, BufReader, Read, Write},
    path::Path,
    thread,
    time::Duration,
};

use interprocess::local_socket::{prelude::*, Listener, ListenerOptions, Name, Stream};

/// A part of the name that only this person can read, so that nobody else on the computer can sit on it and be handed
/// the links.
fn secret(data: &Path) -> io::Result<String> {
    let file = data.join("instance");
    for _ in 0..3 {
        if let Ok(text) = fs::read_to_string(&file) {
            if text.len() == 32 && text.bytes().all(|b| b.is_ascii_hexdigit()) {
                return Ok(text);
            }
            fs::remove_file(&file)?;
        }
        let random = || RandomState::new().build_hasher().finish();
        let text = format!("{:016x}{:016x}", random(), random());
        // create_new: of two programs starting together only one writes, and both then read the same
        match fs::OpenOptions::new().write(true).create_new(true).open(&file) {
            Ok(mut out) => out.write_all(text.as_bytes())?,
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => thread::sleep(Duration::from_millis(100)),
            Err(error) => return Err(error),
        }
    }
    fs::read_to_string(&file)
}

#[cfg(windows)]
fn name(secret: &str) -> io::Result<Name<'static>> {
    use interprocess::local_socket::GenericNamespaced;
    // pipe names are shared by every sign-in on the computer
    format!("systemdesk-viewer-{}-{secret}", crate::platform::session()).to_ns_name::<GenericNamespaced>()
}

#[cfg(not(windows))]
fn name(secret: &str) -> io::Result<Name<'static>> {
    use interprocess::local_socket::GenericFilePath;
    // a socket's path has to be short
    std::env::temp_dir().join(format!("sdv-{}.sock", &secret[..16])).to_fs_name::<GenericFilePath>()
}

fn hand_over(name: Name<'_>, link: &str) -> io::Result<()> {
    let mut stream = Stream::connect(name)?;
    crate::platform::let_the_other_come_forward();
    stream.write_all(link.as_bytes())?;
    stream.write_all(b"\n")?;
    stream.flush()
}

/// `Some` when this is the first start, `None` when a running window has taken the link.
pub fn claim(data: &Path, link: &str) -> io::Result<Option<Listener>> {
    let secret = secret(data)?;
    let mut last = io::Error::from(io::ErrorKind::AddrInUse);
    for _ in 0..20 {
        if hand_over(name(&secret)?, link).is_ok() {
            return Ok(None);
        }
        // try_overwrite: removes what a program that ended badly left behind (not needed for Windows pipes)
        match ListenerOptions::new().name(name(&secret)?).try_overwrite(true).create_sync() {
            Ok(listener) => return Ok(Some(listener)),
            Err(error) => last = error,
        }
        thread::sleep(Duration::from_millis(100));
    }
    Err(last)
}

/// Gives every handed-over link to `take`, for as long as the program runs.
pub fn serve(listener: Listener, take: impl Fn(String) + Send + 'static) {
    thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(stream) = stream else {
                thread::sleep(Duration::from_millis(200));
                continue;
            };
            let mut line = String::new();
            if BufReader::new(stream.take(4096)).read_line(&mut line).is_ok() {
                take(line.trim().to_owned());
            }
        }
    });
}
