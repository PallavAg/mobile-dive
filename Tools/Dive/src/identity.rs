//! What the phone knows this computer by: a certificate it pins, and a token it
//! shows. Both are made once and stay in a folder only this user can read.
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{self, Write},
    os::unix::fs::{DirBuilderExt, OpenOptionsExt},
    path::{Path, PathBuf},
};

pub struct Identity {
    pub certificate: Vec<u8>,
    pub key: Vec<u8>,
    pub token: [u8; 32],
}

pub fn folder() -> io::Result<PathBuf> {
    let home = std::env::var_os("HOME").ok_or_else(|| io::Error::other("HOME is not set"))?;
    let folder = std::env::var_os("DIVE_HOME").map_or_else(|| Path::new(&home).join(".config/dive"), PathBuf::from);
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
        let made = rcgen::generate_simple_self_signed(vec!["dive".to_string()]).map_err(io::Error::other)?;
        let mut token = [0u8; 32];
        getrandom::fill(&mut token).map_err(io::Error::other)?;
        Ok(Self { certificate: made.cert.der().to_vec(), key: made.signing_key.serialize_der(), token })
    }
    fn save(&self, file: &Path) -> io::Result<()> {
        let size = (self.certificate.len() as u32).to_be_bytes();
        let all = [self.token.as_slice(), &size, &self.certificate, &self.key].concat();
        fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(file)?.write_all(&all)
    }
    /// For the phone: the certificate's SHA-256, then the token.
    pub fn secret(&self) -> String {
        URL_SAFE_NO_PAD.encode([Sha256::digest(&self.certificate).as_slice(), &self.token].concat())
    }
    pub fn admits(&self, token: &str) -> bool {
        let Ok(given) = URL_SAFE_NO_PAD.decode(token) else { return false };
        // The same time for every wrong token.
        given.len() == self.token.len() && given.iter().zip(&self.token).fold(0, |all, (a, b)| all | (a ^ b)) == 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_identity_stays_the_same_and_admits_only_its_token() {
        let folder = std::env::temp_dir().join(format!("dive-identity-{}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        let (first, second) = (Identity::load(&folder).unwrap(), Identity::load(&folder).unwrap());
        assert!(first.secret() == second.secret());
        let text = URL_SAFE_NO_PAD.encode(first.token);
        assert!(second.admits(&text) && !second.admits("") && !second.admits(&text[1..]) && !second.admits(&URL_SAFE_NO_PAD.encode([0; 32])));
        assert_eq!(URL_SAFE_NO_PAD.decode(first.secret()).unwrap().len(), 64);
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(folder.join("identity")).unwrap().permissions().mode() & 0o777, 0o600);
        fs::write(folder.join("identity"), b"short").unwrap();
        assert!(Identity::load(&folder).is_err());
        fs::remove_dir_all(folder).unwrap();
    }
}
