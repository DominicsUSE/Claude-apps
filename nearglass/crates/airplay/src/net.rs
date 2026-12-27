//! Socket reads that another thread can interrupt.

use std::io::{self, ErrorKind, Read};
use std::net::TcpStream;
use std::sync::Mutex;
use std::time::{Duration, Instant};

const CHECK: Duration = Duration::from_millis(100);

/// Tells a thread to stop, and why. The first reason wins.
///
/// Shutting the socket down from outside is not enough: on Windows that does not wake a thread
/// already blocked in a read.
#[derive(Default)]
pub struct Closer(Mutex<Option<String>>);

impl Closer {
    pub fn close(&self, reason: impl Into<String>) {
        self.0.lock().unwrap().get_or_insert_with(|| reason.into());
    }

    pub fn is_closed(&self) -> bool {
        self.0.lock().unwrap().is_some()
    }

    pub fn reason(&self) -> Option<String> {
        self.0.lock().unwrap().clone()
    }
}

/// Reads until data arrives, `closer` closes, or the deadline passes.
pub struct Patient<'a> {
    pub stream: &'a TcpStream,
    pub closer: &'a Closer,
    pub deadline: Option<Instant>,
}

/// Call once per socket before using [`Patient`] on it.
pub fn prepare(stream: &TcpStream) -> io::Result<()> {
    // On Windows an accepted socket inherits non-blocking mode from its listener.
    stream.set_nonblocking(false)?;
    stream.set_nodelay(true)?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    stream.set_read_timeout(Some(CHECK))
}

/// Whether the other side still holds the connection open. May take as long as [`CHECK`].
pub fn connected(stream: &TcpStream) -> bool {
    match stream.peek(&mut [0]) {
        Ok(n) => n > 0,
        Err(e) => matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut | ErrorKind::Interrupted),
    }
}

impl Read for Patient<'_> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        loop {
            if let Some(reason) = self.closer.reason() {
                return Err(io::Error::new(ErrorKind::ConnectionAborted, reason));
            }
            if self.deadline.is_some_and(|d| Instant::now() >= d) {
                return Err(io::Error::new(ErrorKind::TimedOut, "the phone went silent"));
            }
            // Windows may lose data when a timeout cancels a real read. Peeking takes nothing.
            match self.stream.peek(&mut [0]) {
                Ok(_) => return self.stream.read(buf),
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut | ErrorKind::Interrupted) => {}
                Err(e) => return Err(e),
            }
        }
    }
}
