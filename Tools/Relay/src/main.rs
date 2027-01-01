//! Lets Mobile Dive reach its own iPhone without a VPN on the phone.
//!
//! iOS refuses control connections that come from the phone itself. Run this on
//! a computer the iPhone can reach, which can also reach the iPhone: a Mac on
//! the same Wi-Fi, or any machine on the same private network. Then turn on
//! Settings > Connection > Use a relay in Mobile Dive and enter its address.
mod relay;

use std::{net::IpAddr, process::exit};

const USAGE: &str = "dive-relay [--port 27042] [--bind ADDRESS]
Connects Mobile Dive back to the iPhone it runs on. --bind listens on one
address only, for example a private network's.";

fn main() {
    let (mut port, mut bind) = (27042u16, None::<IpAddr>);
    let mut words = std::env::args().skip(1);
    while let Some(word) = words.next() {
        let known = match (word.as_str(), words.next()) {
            ("--port", Some(value)) => value.parse().map(|p| port = p).is_ok(),
            ("--bind", Some(value)) => value.parse().map(|a| bind = Some(a)).is_ok(),
            _ => false,
        };
        if !known {
            eprintln!("{USAGE}");
            exit(2);
        }
    }
    let listener = match relay::listen(bind, port) {
        Ok(listener) => listener,
        Err(e) => {
            eprintln!("Couldn't listen on port {port}: {e}");
            exit(1);
        }
    };
    println!("Listening on {}", listener.local_addr().map_or(port.to_string(), |a| a.to_string()));
    relay::serve(listener);
}
