//! The computer's side of Mobile Dive. Each of its two jobs also runs alone.
//!
//! **The relay** lets the app reach its own iPhone without a VPN on the phone. iOS
//! refuses control connections that come from the phone itself. Run it on a
//! computer the iPhone can reach, which can also reach the iPhone: a Mac on the
//! same Wi-Fi, or any machine on the same private network.
//!
//! **Agents** can give Skydive a task on the iPhone and read its answers. The phone
//! connects by itself during a call. `acp` speaks the Agent Client Protocol on
//! stdin and stdout, for editors and agent apps. `ask` does one task from a shell.
mod acp;
mod ask;
mod computer;
mod hub;
mod identity;
mod relay;

use serde_json::json;
use std::{io, net::IpAddr, process::ExitCode, str::FromStr};

const USAGE: &str = "dive serve [--only relay|agent] [--bind ADDRESS] [--wake COMMAND]
                                  wait for the iPhone (keep this running). --bind
                                  listens on one address only, for example a
                                  private network's. COMMAND opens Mobile Dive when
                                  an agent's task needs a call
dive pair [--only relay|agent] [--address A,B] [--print]
                                  copy the code for Settings in Mobile Dive
    Both also take [--relay-port 27042] [--agent-port 27043]
dive acp                          Agent Client Protocol on stdin and stdout
dive ask [--wait] \"TASK\"          one task, answers on stdout (--wait also waits for a call)
dive tell \"TEXT\"                  add to or correct the task that is running
dive answer yes|no                decide what Skydive asks. \"ask\" ends with code 3
                                  to let you, and this goes on with the same task
dive inbox [--wait]               what the owner asked Skydive to pass on
dive hangup                       end the call
dive status                       whether a call is running on the iPhone";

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

#[tokio::main]
async fn main() -> ExitCode {
    match run(std::env::args().skip(1).collect()).await {
        Ok(code) => code,
        Err(()) => {
            eprintln!("{USAGE}");
            ExitCode::from(2)
        }
    }
}

/// An error means words that don't fit.
async fn run(mut words: Vec<String>) -> Result<ExitCode, ()> {
    let relay = option(&mut words, "--relay-port")?.unwrap_or(27042u16);
    let agent = option(&mut words, "--agent-port")?.unwrap_or(27043u16);
    let (relay, agent) = match option::<String>(&mut words, "--only")?.as_deref() {
        None => (Some(relay), Some(agent)),
        Some("relay") => (Some(relay), None),
        Some("agent") => (None, Some(agent)),
        _ => return Err(()),
    };
    let bind = option::<IpAddr>(&mut words, "--bind")?;
    let address = option::<String>(&mut words, "--address")?;
    let wake = option::<String>(&mut words, "--wake")?;
    let print = flag(&mut words, "--print");
    let wait = flag(&mut words, "--wait");
    let result = match words.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["serve"] => serve(bind, relay, agent, wake).await,
        ["pair"] => computer::pair(address, relay, agent, print),
        ["acp"] => acp::run().await,
        ["ask", task] => return Ok(ask::ask(task, wait).await),
        ["tell", text] => ask::tell(json!({"type": "more", "text": text})).await,
        ["answer", word @ ("yes" | "no")] => return Ok(ask::answer(*word == "yes").await),
        ["hangup"] => ask::tell(json!({"type": "hangup"})).await,
        ["inbox"] => ask::inbox(wait).await,
        ["status"] => ask::status().await,
        _ => return Err(()),
    };
    Ok(result.map_or_else(
        |e| {
            eprintln!("dive: {e}");
            ExitCode::FAILURE
        },
        |()| ExitCode::SUCCESS,
    ))
}

async fn serve(bind: Option<IpAddr>, relay: Option<u16>, agent: Option<u16>, wake: Option<String>) -> io::Result<()> {
    if let Some(port) = relay {
        let listener = relay::listen(bind, port).map_err(|e| busy(port, e))?;
        println!("Relay on {}", listener.local_addr()?);
        // Its connections have threads of their own, so agents never hold them up.
        std::thread::spawn(move || relay::serve(listener));
    }
    match agent {
        Some(port) => hub::serve(bind, port, wake).await,
        None => std::future::pending().await,
    }
}
fn busy(port: u16, e: io::Error) -> io::Error {
    io::Error::other(format!("couldn't listen on port {port}: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn options_are_taken_out_and_bad_ones_are_reported() {
        let mut words: Vec<String> = ["pair", "--relay-port", "5000", "--print"].map(String::from).to_vec();
        assert_eq!(option(&mut words, "--relay-port"), Ok(Some(5000u16)));
        assert_eq!(option::<IpAddr>(&mut words, "--bind"), Ok(None));
        assert!(flag(&mut words, "--print") && !flag(&mut words, "--print"));
        assert_eq!(words, ["pair"]);
        for bad in [["serve", "--relay-port", "x"].as_slice(), &["serve", "--bind"], &["serve", "--port", "1"], &["serve", "--only", "both"], &["ask"], &["answer", "maybe"], &[]] {
            assert!(run(bad.iter().map(|w| w.to_string()).collect()).await.is_err(), "{bad:?}");
        }
    }
}
