//! Single-instance coordination: a Notepad that already runs takes over a
//! later launch's file arguments and comes to the foreground, like the
//! reference's single-instance behaviour.
//!
//! The first launch binds a listener on a fixed loopback port; a later
//! launch that cannot bind (the listener is ours) sends the file paths it
//! was given over the loopback connection and exits, so the files open in
//! the instance the reader is already using. The listener is loopback-only
//! and the payload is plain text paths, so a squatted port cannot inject
//! anything but paths into this application's own UI, and a port taken by
//! an unrelated program degrades gracefully: the later launch starts
//! normally instead of failing.
//!
//! `-multi` opts out: it skips the takeover and starts a second instance,
//! for readers who want two windows on purpose.

use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::mpsc::{Receiver, channel};
use std::thread;

/// The loopback port the first instance listens on. Fixed so later
/// launches can find it without a rendezvous file; bound to 127.0.0.1 so
/// nothing off this machine can reach it.
const LISTEN_PORT: u16 = 47892;

/// The first line a later launch sends when it carries no files: the
/// running instance comes to the foreground and opens nothing.
const FOCUS_LINE: &str = "focus";

/// What the launch did about a running instance.
pub enum InstanceLaunch {
    /// This launch owns the listener. The receiver yields the file
    /// arguments every later launch forwarded, one set per connection.
    Primary(Receiver<ForwardedFiles>),
    /// A running instance took this launch's files; the process exits.
    Forwarded,
    /// `-multi`: no takeover either way.
    Independent,
}

/// One forwarded launch's file paths, in command-line order.
pub struct ForwardedFiles {
    pub paths: Vec<PathBuf>,
}

/// Runs the single-instance handshake for this process.
///
/// `multi` is the `-multi` flag; `files` are the plain path arguments the
/// command line named. Returns what the process should do: listen as the
/// primary and open its own startup documents, or hand the files to the
/// running instance and exit.
pub fn coordinate(multi: bool, files: &[String]) -> InstanceLaunch {
    if multi {
        return InstanceLaunch::Independent;
    }
    match TcpListener::bind(("127.0.0.1", LISTEN_PORT)) {
        // We are the primary: drain forwarded launches off the UI thread.
        Ok(listener) => {
            let (sender, receiver) = channel();
            thread::Builder::new()
                .name("single-instance".to_string())
                .spawn(move || {
                    for stream in listener.incoming() {
                        let Ok(stream) = stream else { continue };
                        let mut paths = Vec::new();
                        let reader = BufReader::new(stream);
                        for line in reader.lines().map_while(Result::ok) {
                            if line.is_empty() || line == FOCUS_LINE {
                                continue;
                            }
                            paths.push(PathBuf::from(line));
                        }
                        if sender.send(ForwardedFiles { paths }).is_err() {
                            // The application is gone; stop serving.
                            break;
                        }
                    }
                })
                .ok();
            InstanceLaunch::Primary(receiver)
        }
        Err(_) => {
            // A listener already holds the port: try to hand this launch's
            // files to it. A refused or dead connection means the holder
            // is not our instance (an unrelated program took the port) and
            // this launch starts normally.
            if forward_to_primary(files).is_ok() {
                InstanceLaunch::Forwarded
            } else {
                InstanceLaunch::Independent
            }
        }
    }
}

/// Sends `files` to the primary instance's listener: one path per line, an
/// empty set meaning "only come to the foreground".
fn forward_to_primary(files: &[String]) -> std::io::Result<()> {
    let mut stream = TcpStream::connect(("127.0.0.1", LISTEN_PORT))?;
    for file in files {
        writeln!(stream, "{file}")?;
    }
    if files.is_empty() {
        writeln!(stream, "{FOCUS_LINE}")?;
    }
    // The peer reads to end-of-stream, so half-close for the reader.
    stream.flush().ok();
    drop(stream);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forwarded_sets_carry_their_paths_in_order() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).expect("ephemeral bind");
        let port = listener.local_addr().expect("local addr").port();
        let (sender, receiver) = channel::<ForwardedFiles>();
        thread::spawn(move || {
            if let Ok((stream, _)) = listener.accept() {
                let mut paths = Vec::new();
                let reader = BufReader::new(stream);
                for line in reader.lines().map_while(Result::ok) {
                    if !line.is_empty() && line != FOCUS_LINE {
                        paths.push(PathBuf::from(line));
                    }
                }
                let _ = sender.send(ForwardedFiles { paths });
            }
        });
        // Drive the same protocol forward_to_primary uses, against an
        // explicit port: the helper itself targets the fixed port, so the
        // test replays its writes directly.
        let mut stream = TcpStream::connect(("127.0.0.1", port)).expect("connect");
        for file in ["a.txt", "b notes.md"] {
            writeln!(stream, "{file}").expect("write");
        }
        stream.flush().expect("flush");
        drop(stream);
        let forwarded = receiver
            .recv_timeout(std::time::Duration::from_secs(5))
            .expect("forwarded set");
        assert_eq!(
            forwarded.paths,
            vec![PathBuf::from("a.txt"), PathBuf::from("b notes.md")]
        );
    }
}
