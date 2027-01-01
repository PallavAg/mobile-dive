//! What Mobile Dive needs to know about this computer: its name, where to find
//! it and what it offers. `pair` packs that into one code.
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use crate::identity::{folder, Identity};
use serde_json::{json, Value};
use std::{
    io::{self, Write},
    net::{IpAddr, Ipv4Addr},
    process::{Command, Stdio},
};

/// As many as the app takes.
const MOST: usize = 6;

/// `dive2.` and then JSON in base64url: `name`, `hosts` in order of preference,
/// and a port for each thing the computer offers, `relay` and `agent`. Only an
/// offer for agents has a `secret`, see `Identity`.
fn code(offer: &Value) -> String {
    format!("dive2.{}", URL_SAFE_NO_PAD.encode(offer.to_string()))
}

pub fn pair(address: Option<String>, relay: Option<u16>, agent: Option<u16>, print: bool) -> io::Result<()> {
    let hosts: Vec<String> = match address {
        Some(text) => text.split(',').map(|host| host.trim().to_string()).filter(|host| !host.is_empty()).collect(),
        None => addresses(),
    };
    if hosts.is_empty() {
        return Err(io::Error::other("no address found. Give one with --address."));
    }
    if hosts.len() > MOST {
        return Err(io::Error::other(format!("a code holds up to {MOST} addresses")));
    }
    let shown = hosts.join(", ");
    let mut offer = json!({"name": name().unwrap_or_else(|| hosts[0].clone()), "hosts": hosts});
    if let Some(port) = relay {
        offer["relay"] = port.into();
    }
    if let Some(port) = agent {
        offer["agent"] = port.into();
        offer["secret"] = Identity::load(&folder()?)?.secret().into();
    }
    let code = code(&offer);
    if print || !cfg!(target_os = "macos") {
        println!("{code}");
        return Ok(());
    }
    let mut copy = Command::new("pbcopy").stdin(Stdio::piped()).spawn()?;
    copy.stdin.take().ok_or_else(|| io::Error::other("no clipboard"))?.write_all(code.as_bytes())?;
    copy.wait()?;
    println!("Copied the code for {shown}.\nOn the iPhone, open Settings in Mobile Dive and tap Paste code:");
    if relay.is_some() {
        println!("- under Connection, with Use a relay on, to do without a VPN");
    }
    if agent.is_some() {
        println!("- under Agents, to let agents give tasks\nThe code lets its holder give tasks to Skydive, so don't share it.");
    }
    Ok(())
}

fn said(program: &str, words: &[&str]) -> Option<String> {
    let out = Command::new(program).args(words).output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
    (out.status.success() && !text.is_empty()).then_some(text)
}
/// The name its owner gave it.
fn name() -> Option<String> {
    let name = if cfg!(target_os = "macos") { said("scutil", &["--get", "ComputerName"]) } else { said("hostname", &[]) };
    name.map(|name| name.chars().take(60).collect())
}

/// This computer's name on the local network, and its address on a private
/// network such as Tailscale. A Linux computer may not announce its name, so its
/// local address goes along.
fn addresses() -> Vec<String> {
    let mac = cfg!(target_os = "macos");
    let name = if mac { said("scutil", &["--get", "LocalHostName"]) } else { said("hostname", &["-s"]) };
    let mut found: Vec<String> = name.map(|name| format!("{}.local", name.trim_end_matches(".local"))).into_iter().collect();
    let all: Vec<Ipv4Addr> = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .iter()
        .filter(|one| !["docker", "br-", "veth", "virbr"].iter().any(|made| one.name.starts_with(made)))
        .filter_map(|one| if let IpAddr::V4(ip) = one.ip() { Some(ip) } else { None })
        .collect();
    found.extend(all.iter().filter(|ip| !mac && ip.is_private()).map(Ipv4Addr::to_string));
    found.extend(all.iter().filter(|ip| shared(ip)).map(Ipv4Addr::to_string));
    found.truncate(MOST);
    found
}
/// 100.64.0.0/10, which Tailscale uses.
fn shared(ip: &Ipv4Addr) -> bool {
    ip.octets()[0] == 100 && (64..128).contains(&ip.octets()[1])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_holds_what_the_app_reads() {
        let offer = json!({"name": "Ana's Mac", "hosts": ["mac.local", "100.64.0.1"], "relay": 27042});
        let text = code(&offer);
        let back = URL_SAFE_NO_PAD.decode(text.strip_prefix("dive2.").unwrap()).unwrap();
        assert_eq!(serde_json::from_slice::<Value>(&back).unwrap(), offer);
    }

    #[test]
    fn only_private_network_addresses_count_as_shared() {
        assert!(shared(&Ipv4Addr::new(100, 64, 0, 1)) && shared(&Ipv4Addr::new(100, 127, 255, 1)));
        assert!(!shared(&Ipv4Addr::new(100, 128, 0, 1)) && !shared(&Ipv4Addr::new(192, 168, 1, 2)));
    }
}
