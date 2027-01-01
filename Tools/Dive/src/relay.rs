//! The relay connects back only to the address a request came from, and only to
//! the ports where iOS puts this service, so it can't be used to reach anything
//! else. What it passes on is encrypted between the app and iOS.
//!
//! Request: `DIVE`, version 1, command 1, port (two bytes, big endian).
//! Answer: `DIVE`, version 1, status. After status 0, bytes pass both ways.
use socket2::{SockRef, TcpKeepalive};
use std::{
    io::{self, ErrorKind, Read, Write},
    net::{IpAddr, Ipv4Addr, Ipv6Addr, Shutdown, SocketAddr, TcpListener, TcpStream},
    sync::atomic::{AtomicUsize, Ordering},
    thread,
    time::Duration,
};

const MAGIC: &[u8; 5] = b"DIVE\x01";
const CONNECT: u8 = 1;
const LOWEST: u16 = 49152;
const LOCKDOWN: u16 = 62078;
const DIAL: Duration = Duration::from_secs(2);
const GREETING: Duration = Duration::from_secs(5);
const LIMIT: usize = 256;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(u8)]
enum Status {
    Connected = 0,
    Refused = 1,
    NoAnswer = 2,
    Unreachable = 3,
    NotAllowed = 4,
}

pub fn listen(address: Option<IpAddr>, port: u16) -> io::Result<TcpListener> {
    match address {
        Some(address) => TcpListener::bind((address, port)),
        // Takes IPv4 too, except where a system has IPv6 turned off.
        None => TcpListener::bind((Ipv6Addr::UNSPECIFIED, port))
            .or_else(|_| TcpListener::bind((Ipv4Addr::UNSPECIFIED, port))),
    }
}

pub fn serve(listener: TcpListener) {
    static OPEN: AtomicUsize = AtomicUsize::new(0);
    for near in listener.incoming() {
        let Ok(near) = near else {
            // Out of sockets for a moment.
            thread::sleep(Duration::from_millis(50));
            continue;
        };
        if OPEN.fetch_add(1, Ordering::Relaxed) >= LIMIT {
            OPEN.fetch_sub(1, Ordering::Relaxed);
            continue;
        }
        thread::spawn(move || {
            let _ = handle(near);
            OPEN.fetch_sub(1, Ordering::Relaxed);
        });
    }
}

fn handle(mut near: TcpStream) -> io::Result<()> {
    prepare(&near)?;
    near.set_read_timeout(Some(GREETING))?;
    let mut request = [0u8; 8];
    near.read_exact(&mut request)?;
    near.set_read_timeout(None)?;
    if &request[..5] != MAGIC || request[5] != CONNECT {
        return Ok(());
    }
    let (status, far) = dial(near.peer_addr()?, u16::from_be_bytes([request[6], request[7]]));
    near.write_all(&[MAGIC.as_slice(), &[status as u8]].concat())?;
    let Some(far) = far else { return Ok(()) };
    prepare(&far)?;
    let (from, to) = (near.try_clone()?, far.try_clone()?);
    let up = thread::spawn(move || pass(from, to));
    pass(far, near);
    let _ = up.join();
    Ok(())
}

fn dial(mut peer: SocketAddr, port: u16) -> (Status, Option<TcpStream>) {
    if port < LOWEST || port == LOCKDOWN {
        return (Status::NotAllowed, None);
    }
    // Keeps the interface of a link-local address.
    peer.set_port(port);
    match TcpStream::connect_timeout(&peer, DIAL) {
        Ok(far) => (Status::Connected, Some(far)),
        Err(e) => {
            // The phone can only say that it failed. Here is why.
            eprintln!("Couldn't connect back to the iPhone: {e}");
            match e.kind() {
                ErrorKind::ConnectionRefused => (Status::Refused, None),
                ErrorKind::TimedOut | ErrorKind::WouldBlock => (Status::NoAnswer, None),
                _ => (Status::Unreachable, None),
            }
        }
    }
}

/// A phone that left without a word must not hold its place forever.
fn prepare(stream: &TcpStream) -> io::Result<()> {
    stream.set_nodelay(true)?;
    let alive = TcpKeepalive::new().with_time(Duration::from_secs(30)).with_interval(Duration::from_secs(10));
    SockRef::from(stream).set_tcp_keepalive(&alive)
}

fn pass(mut from: TcpStream, mut to: TcpStream) {
    if io::copy(&mut from, &mut to).is_ok() {
        let _ = to.shutdown(Shutdown::Write);
    } else {
        let _ = from.shutdown(Shutdown::Both);
        let _ = to.shutdown(Shutdown::Both);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn start() -> SocketAddr {
        let listener = listen(Some(Ipv4Addr::LOCALHOST.into()), 0).unwrap();
        let address = listener.local_addr().unwrap();
        thread::spawn(move || serve(listener));
        address
    }
    fn ask(relay: SocketAddr, port: u16) -> (TcpStream, Vec<u8>) {
        let mut stream = TcpStream::connect(relay).unwrap();
        stream.write_all(&[b"DIVE\x01\x01".as_slice(), &port.to_be_bytes()].concat()).unwrap();
        let mut answer = vec![0; 6];
        stream.read_exact(&mut answer).unwrap();
        (stream, answer)
    }
    /// Sends back what it gets, once the other side is done.
    fn echo() -> u16 {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        thread::spawn(move || {
            for stream in listener.incoming() {
                let mut stream = stream.unwrap();
                let mut all = Vec::new();
                stream.read_to_end(&mut all).unwrap();
                stream.write_all(&all).unwrap();
            }
        });
        port
    }

    #[test]
    fn bytes_pass_both_ways_and_each_end_closes() {
        let (mut stream, answer) = ask(start(), echo());
        assert_eq!(answer, b"DIVE\x01\x00");
        let sent: Vec<u8> = (0..3_000_000u32).map(|i| (i % 251) as u8).collect();
        stream.write_all(&sent).unwrap();
        stream.shutdown(Shutdown::Write).unwrap();
        let mut back = Vec::new();
        stream.read_to_end(&mut back).unwrap();
        assert!(back == sent);
    }

    #[test]
    fn only_the_ports_of_the_service_are_allowed() {
        let relay = start();
        for port in [0, 22, 443, 27042, 49151, LOCKDOWN] {
            assert_eq!(ask(relay, port).1[5], Status::NotAllowed as u8, "{port}");
        }
        let closed = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap().local_addr().unwrap().port();
        assert_eq!(ask(relay, closed).1[5], Status::Refused as u8);
    }

    #[test]
    fn anything_else_gets_no_answer() {
        let relay = start();
        for words in [b"GET / HT", b"DIVE\x02\x01\xc0\x00", b"DIVE\x01\x09\xc0\x00"] {
            let mut stream = TcpStream::connect(relay).unwrap();
            stream.write_all(words).unwrap();
            let mut all = Vec::new();
            let _ = stream.read_to_end(&mut all);
            assert!(all.is_empty());
        }
    }
}
