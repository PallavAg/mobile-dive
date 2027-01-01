//! What the phone knows this computer by: a certificate it pins, and a token it
//! shows. Both are made once and stay in a folder only this user can read.
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{self, Write},
    net::IpAddr,
    os::unix::fs::{DirBuilderExt, OpenOptionsExt},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

pub struct Identity {
    pub certificate: Vec<u8>,
    pub key: Vec<u8>,
    pub token: [u8; 32],
}

pub fn folder() -> io::Result<PathBuf> {
    let home = std::env::var_os("HOME").ok_or_else(|| io::Error::other("HOME is not set"))?;
    let folder = std::env::var_os("DIVE_AGENT_HOME").map_or_else(|| Path::new(&home).join(".config/dive-agent"), PathBuf::from);
    fs::DirBuilder::new().recursive(true).mode(0o700).create(&folder)?;
    Ok(folder)
}

impl Identity {
    pub fn load(folder: &Path) -> io::Result<Self> {
        let file = folder.join("identity");
        if !file.exists() {
            Self::new()?.save(&file)?;
        }
        let all = fs::read(&file)?;
        let broken = || io::Error::other(format!("{} is damaged. Remove it and pair again.", file.display()));
        let (token, rest) = all.split_first_chunk::<32>().ok_or_else(broken)?;
        let (size, rest) = rest.split_first_chunk::<4>().ok_or_else(broken)?;
        let (certificate, key) = rest.split_at_checked(u32::from_be_bytes(*size) as usize).ok_or_else(broken)?;
        Ok(Self { certificate: certificate.to_vec(), key: key.to_vec(), token: *token })
    }
    fn new() -> io::Result<Self> {
        let made = rcgen::generate_simple_self_signed(vec!["dive-agent".to_string()]).map_err(io::Error::other)?;
        let mut token = [0u8; 32];
        getrandom::fill(&mut token).map_err(io::Error::other)?;
        Ok(Self { certificate: made.cert.der().to_vec(), key: made.signing_key.serialize_der(), token })
    }
    fn save(&self, file: &Path) -> io::Result<()> {
        let size = (self.certificate.len() as u32).to_be_bytes();
        let all = [self.token.as_slice(), &size, &self.certificate, &self.key].concat();
        fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(file)?.write_all(&all)
    }
    /// `dive1.` with the certificate's SHA-256 and the token, then where to find it.
    fn code(&self, address: &str, port: u16) -> String {
        let secret = [Sha256::digest(&self.certificate).as_slice(), &self.token].concat();
        format!("dive1.{}@{address}:{port}", URL_SAFE_NO_PAD.encode(secret))
    }
    pub fn admits(&self, token: &str) -> bool {
        let Ok(given) = URL_SAFE_NO_PAD.decode(token) else { return false };
        // The same time for every wrong token.
        given.len() == self.token.len() && given.iter().zip(&self.token).fold(0, |all, (a, b)| all | (a ^ b)) == 0
    }
}

/// This computer's name on the local network, and its address on a private
/// network such as Tailscale, which uses 100.64.0.0/10.
fn addresses() -> Vec<String> {
    let mut found = Vec::new();
    let name = if cfg!(target_os = "macos") { ("scutil", ["--get", "LocalHostName"].as_slice()) } else { ("hostname", [].as_slice()) };
    if let Ok(out) = Command::new(name.0).args(name.1).output() {
        let name = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if !name.is_empty() {
            found.push(format!("{}.local", name.trim_end_matches(".local")));
        }
    }
    for interface in if_addrs::get_if_addrs().unwrap_or_default() {
        if let IpAddr::V4(ip) = interface.ip() {
            if ip.octets()[0] == 100 && (64..128).contains(&ip.octets()[1]) {
                found.push(ip.to_string());
            }
        }
    }
    found
}

pub fn pair(address: Option<String>, port: u16, print: bool) -> io::Result<()> {
    let address = address.unwrap_or_else(|| addresses().join(","));
    if address.is_empty() {
        return Err(io::Error::other("no address found. Give one with --address."));
    }
    let code = Identity::load(&folder()?)?.code(&address, port);
    if print || !cfg!(target_os = "macos") {
        println!("{code}");
        return Ok(());
    }
    let mut copy = Command::new("pbcopy").stdin(Stdio::piped()).spawn()?;
    copy.stdin.take().ok_or_else(|| io::Error::other("no clipboard"))?.write_all(code.as_bytes())?;
    copy.wait()?;
    println!("Copied the code for {address}.\nOn the iPhone, open Mobile Dive > Settings > Agents and tap Paste.\nThe code lets its holder give tasks to Skydive, so don't share it.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_identity_stays_the_same_and_admits_only_its_token() {
        let folder = std::env::temp_dir().join(format!("dive-identity-{}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        let (first, second) = (Identity::load(&folder).unwrap(), Identity::load(&folder).unwrap());
        assert!(first.code("mac.local", 1) == second.code("mac.local", 1));
        let text = URL_SAFE_NO_PAD.encode(first.token);
        assert!(second.admits(&text) && !second.admits("") && !second.admits(&text[1..]) && !second.admits(&URL_SAFE_NO_PAD.encode([0; 32])));
        let code = first.code("mac.local,100.64.0.1", 27043);
        let secret = code.strip_prefix("dive1.").unwrap().split('@').next().unwrap();
        assert_eq!(URL_SAFE_NO_PAD.decode(secret).unwrap().len(), 64);
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(folder.join("identity")).unwrap().permissions().mode() & 0o777, 0o600);
        fs::write(folder.join("identity"), b"short").unwrap();
        assert!(Identity::load(&folder).is_err());
        fs::remove_dir_all(folder).unwrap();
    }
}
