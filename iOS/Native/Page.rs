//! Opens a web address in Safari or a page of Settings, the way Xcode hands an
//! address to an app.
//! The app's own launch request has no place for one. Nothing is read back but
//! whether iOS accepted it.
use super::{c_string, flight_names::ask, RRDevice};
use idevice::{core_device::CoreDeviceServiceClient, ReadWrite};
use plist::{Dictionary, Value};
use std::ffi::{c_char, CStr};

const SERVICE: &str = "com.apple.coredevice.appservice";
const LAUNCH: &str = "com.apple.coredevice.feature.launchapplication";

fn dict<const N: usize>(entries: [(&str, Value); N]) -> Value {
    Value::Dictionary(entries.into_iter().map(|(key, value)| (key.to_string(), value)).collect::<Dictionary>())
}
fn request(address: &str) -> Option<Dictionary> {
    let app = if address.starts_with("https://") {"com.apple.mobilesafari"}
        else if ["prefs:root=", "settings-navigation://com.apple.Settings."].iter().any(|start| address.starts_with(start)) {"com.apple.Preferences"} else {return None};
    if address.len() > 600 || !address.bytes().all(|b| b.is_ascii_graphic()) {return None}
    let mut none = Vec::new();
    Value::Dictionary(Dictionary::new()).to_writer_xml(&mut none).ok()?;
    dict([
        ("applicationSpecifier", dict([("bundleIdentifier", dict([("_0", app.into())]))])),
        ("options", dict([
            ("arguments", Value::Array(vec![])),
            ("environmentVariables", dict([])),
            ("standardIOUsesPseudoterminals", true.into()),
            ("startStopped", false.into()),
            ("terminateExisting", false.into()),
            ("user", dict([("active", true.into())])),
            ("platformSpecificOptions", Value::Data(none)),
            ("payloadURL", dict([("relative", address.into())])),
        ])),
        ("standardIOIdentifiers", dict([])),
    ]).into_dictionary()
}
/// JSON {"ok":true} once iOS has started or brought back the app with it.
/// # Safety
/// The device is live. Address is a NUL-terminated string. The caller frees
/// the answer with rr_string_free.
#[no_mangle]
pub unsafe extern "C" fn flight_open_page(device: *mut RRDevice, address: *const c_char) -> *mut c_char {
    let device = unsafe { device.as_ref() };
    let address = (!address.is_null()).then(|| unsafe { CStr::from_ptr(address) }.to_str().ok()).flatten();
    let opened = device.zip(address.and_then(request)).and_then(|(device, request)| {
        ask(device, 4000, |mut handle, handshake| async move {
            let port = handshake.services.get(SERVICE)?.port;
            let stream: Box<dyn ReadWrite> = Box::new(handle.connect(port).await.ok()?);
            let mut service = CoreDeviceServiceClient::new(stream).await.ok()?;
            service.invoke_with_plist(LAUNCH, request).await.ok()?.as_dictionary()?.get("processToken").map(|_| ())
        })
    });
    c_string(if opened.is_some() { r#"{"ok":true}"# } else { r#"{"ok":false,"error":"page"}"# }.into())
}
