//! The computer's side of Mobile Dive.
//!
//! `serve` lets the app reach its own iPhone without a VPN on the phone. iOS
//! refuses control connections that come from the phone itself. Run this on a
//! computer the iPhone can reach, which can also reach the iPhone: a Mac on the
//! same Wi-Fi, or any machine on the same private network. `pair` copies a code
//! that tells Mobile Dive where the computer is.
mod computer;
mod relay;

use std::{io, net::IpAddr, process::ExitCode, str::FromStr};

const USAGE: &str = "dive serve [--relay-port 27042] [--bind ADDRESS]
                                  connect Mobile Dive back to the iPhone it runs on
                                  (keep this running). --bind listens on one address
                                  only, for example a private network's
dive pair [--address A,B] [--relay-port 27042] [--print]
                                  copy the code for Settings > Connection in Mobile Dive";

/// Takes `name` and its value out of `words`. An error means a value that doesn't fit.
fn option<T: FromStr>(words: &mut Vec<String>, name: &str) -> Result<Option<T>, ()> {
    let Some(at) = words.iter().position(|w| w == name) else { return Ok(None) };
    words.remove(at);
    if at == words.len() {
        return Err(());
    }
    words.remove(at).parse().map(Some).map_err(|_| ())
}
fn flag(words: &mut Vec<String>, name: &str) -> bool {
    let at = words.iter().position(|w| w == name);
    at.map(|at| words.remove(at)).is_some()
}

fn main() -> ExitCode {
    match run(std::env::args().skip(1).collect()) {
        Ok(Ok(())) => ExitCode::SUCCESS,
        Ok(Err(e)) => {
            eprintln!("dive: {e}");
            ExitCode::FAILURE
        }
        Err(()) => {
            eprintln!("{USAGE}");
            ExitCode::from(2)
        }
    }
}

fn run(mut words: Vec<String>) -> Result<io::Result<()>, ()> {
    let relay = option(&mut words, "--relay-port")?.unwrap_or(27042u16);
    let bind = option::<IpAddr>(&mut words, "--bind")?;
    let address = option::<String>(&mut words, "--address")?;
    let print = flag(&mut words, "--print");
    match words.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["serve"] => Ok(serve(bind, relay)),
        ["pair"] => Ok(computer::pair(address, relay, print)),
        _ => Err(()),
    }
}

fn serve(bind: Option<IpAddr>, port: u16) -> io::Result<()> {
    let listener = relay::listen(bind, port).map_err(|e| io::Error::other(format!("couldn't listen on port {port}: {e}")))?;
    println!("Relay on {}", listener.local_addr()?);
    relay::serve(listener);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn options_are_taken_out_and_bad_ones_are_reported() {
        let mut words: Vec<String> = ["pair", "--relay-port", "5000", "--print"].map(String::from).to_vec();
        assert_eq!(option(&mut words, "--relay-port"), Ok(Some(5000u16)));
        assert_eq!(option::<IpAddr>(&mut words, "--bind"), Ok(None));
        assert!(flag(&mut words, "--print") && !flag(&mut words, "--print"));
        assert_eq!(words, ["pair"]);
        for bad in [["serve", "--relay-port", "x"].as_slice(), &["serve", "--bind"], &["serve", "--port", "1"], &[]] {
            assert!(run(bad.iter().map(|w| w.to_string()).collect()).is_err(), "{bad:?}");
        }
    }
}
