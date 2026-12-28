//! Keep the PID binding local to this connection. No page content,
//! app catalog, labels, or field values are needed to detect app switches.
//! Names of controls are read only when asked for, by the AI on this phone.
//! Lookups never hold the device while they wait, so a slow app in front can't
//! delay a tap. Inputs and lookups run side by side.
use super::{c_string, find_touchscreen, quoted, with_room, AdapterHandle, Link, RRDevice, Stop};
use ictl_ax::{tree::trait_bit, ObjectRef, Session};
use idevice::{core_device::{AppServiceClient, IndigoHidClient, UniversalHidServiceClient}, ReadWrite, RsdService as _};
use std::{ffi::c_char, sync::Mutex, time::{Duration, Instant}};

type Ax = Session<Box<dyn ReadWrite>>;
type Status<T> = Result<T, &'static str>;

/// What a lookup needs of the device, taken once.
struct Way {
    device: usize,
    handle: AdapterHandle,
    port: u16,
    stop: Stop,
}
#[derive(Default)]
struct State {
    way: Option<Way>,
    ax: Option<Ax>,
    runtime: Option<tokio::runtime::Handle>,
}
pub struct FlightContext(Mutex<State>);

fn way(link: &Link, device: usize) -> Status<Way> {
    let port = link.handshake.services.get(ictl_ax::SERVICE).ok_or("ax-unavailable")?.port;
    Ok(Way { device, handle: link.handle.clone(), port, stop: Stop(link.stop.0) })
}
// Relinquish this client's subscription while its paired link is still alive.
// A broken or interrupted channel must never receive another request.
async fn release_reader(ax:Ax) {
    if !ax.is_closed() {ax.close_within(Duration::from_millis(200)).await}
}
/// The app in front, and the channel that said so.
async fn front(state:&mut State,budget:Duration)->Status<(Ax,ObjectRef)> {
    let way=state.way.as_mut().ok_or("ax-unavailable")?;
    if way.stop.raised() {return Err("stopped")}
    // A channel that already failed answers at once. Open another in the same
    // lookup, and never keep one that didn't answer for the next.
    let mut kept=state.ax.take().filter(|ax|!ax.is_closed());
    let (ax,front)=loop {
        let reused=kept.is_some();
        let ax=match kept.take() {
            Some(ax)=>ax,
            None=>{
                let stream:Box<dyn ReadWrite>=Box::new(way.handle.connect(way.port).await.map_err(|_|"ax-connect")?);
                Ax::connect(stream,budget).await.map_err(|_|"ax-handshake")?
            }
        };
        match ax.frontmost_app_within(budget).await {
            Ok(front)=>break (ax,front),
            Err(_) if reused && ax.is_closed()=>{}
            Err(_)=>{release_reader(ax).await;return Err("foreground")},
        }
    };
    if way.stop.raised() {release_reader(ax).await;return Err("stopped")}
    if front.pid<=0 {release_reader(ax).await;return Err("invalid-pid")}
    Ok((ax,front))
}
async fn read(state:&mut State,budget:Duration)->Status<String> {
    let (ax,front)=front(state,budget).await?;
    state.ax=Some(ax);
    Ok(format!(r#"{{"ok":true,"pid":{}}}"#,front.pid))
}
async fn names(state:&mut State,budget:Duration)->Status<String> {
    let start=Instant::now();
    let (ax,front)=front(state,budget).await?;
    let said=list(&ax,front,budget.saturating_sub(start.elapsed()).saturating_sub(Duration::from_millis(60))).await;
    if !ax.is_closed() {state.ax=Some(ax)}
    said
}
/// What the app in front calls its controls and where to touch them, in parts
/// of the screen. No values, so nothing that was typed. Only of a switch, whether it is on.
async fn list(ax:&Ax,front:ObjectRef,budget:Duration)->Status<String> {
    const TOUCHED:u64=trait_bit::BUTTON|trait_bit::LINK|trait_bit::KEYBOARD_KEY|trait_bit::SEARCH_FIELD|trait_bit::ADJUSTABLE|trait_bit::TEXT_FIELD|trait_bit::EXPANDS|trait_bit::SWITCH;
    let start=Instant::now();
    let (all,cut)=ax.walk_names(front,240,budget,trait_bit::KEYBOARD_KEY).await.map_err(|_|"elements")?;
    let (_,_,wide,tall)=all.first().and_then(|app|app.frame).filter(|f|f.2>0.0 && f.3>0.0).ok_or("elements")?;
    let mut items=Vec::new();
    let mut switches=0;
    for e in &all[1..] {
        let Some((x,y,w,h))=e.frame.filter(|_|!e.label.is_empty() && e.label.len()<=400) else {continue};
        // A web page is another process inside the app. It counts from the corner of the view that shows it.
        let mut host=e.parent;
        while let Some(i)=host.filter(|i|all[*i].pid()!=front.pid) {host=all[i].parent}
        let (dx,dy)=if e.pid()==front.pid {(0.0,0.0)} else {host.filter(|i|*i>0).and_then(|i|all[i].frame).map_or((0.0,0.0),|f|(f.0,f.1))};
        let (tx,ty)=e.activation.filter(|p|(x-1.0..=x+w+1.0).contains(&p.0) && (y-1.0..=y+h+1.0).contains(&p.1)).unwrap_or((x+w/2.0,y+h/2.0));
        let (x,y,tx,ty)=(x+dx,y+dy,tx+dx,ty+dy);
        if ![x,y,w,h,tx,ty].iter().all(|n|n.is_finite()) || !(0.0..=wide).contains(&tx) || !(0.0..=tall).contains(&ty) {continue}
        let mut on="";
        if let Some(switch)=e.object.filter(|_|e.traits&trait_bit::SWITCH!=0 && switches<12) {
            switches+=1;
            let left=budget.saturating_sub(start.elapsed()).min(Duration::from_millis(400));
            on=match ax.switch_on(switch,left).await {Some(true)=>r#","on":true"#,Some(false)=>r#","on":false"#,None=>""};
        }
        items.push(format!(r#"{{"label":{},"x":{:.4},"y":{:.4},"left":{:.4},"top":{:.4},"wide":{:.4},"tall":{:.4},"touched":{},"chosen":{},"back":{}{on}}}"#,
            quoted(&e.label),tx/wide,ty/tall,x/wide,y/tall,w/wide,h/tall,e.traits&TOUCHED!=0,e.traits&trait_bit::SELECTED!=0,e.traits&trait_bit::BACK!=0));
    }
    Ok(format!(r#"{{"ok":true,"whole":{},"upright":{},"items":[{}]}}"#,cut.is_none(),tall>=wide,items.join(",")))
}
fn error(reason:&str)->*mut c_char {
    c_string(format!(r#"{{"ok":false,"reason":{}}}"#,quoted(reason)))
}
unsafe fn fetch(ctx:*mut FlightContext,dev:*mut RRDevice,timeout_ms:u32,named:bool)->*mut c_char {
    let (Some(ctx),Some(device))=(unsafe{ctx.as_ref()},unsafe{dev.as_ref()}) else{return error("invalid")};
    let budget=Duration::from_millis(u64::from(timeout_ms.min(6000)));
    let start=Instant::now();
    let answer=with_room(|| {
        let mut state=ctx.0.try_lock().map_err(|_|"busy".to_owned())?;
        let key=std::ptr::from_ref(device) as usize;
        if state.way.as_ref().is_some_and(|way|way.device!=key) {return Err("connection-changed".into())}
        if state.way.is_none() {
            // Held only to copy the address. An input under way ends first.
            state.way=Some(way(&device.link.lock().unwrap_or_else(|e|e.into_inner()),key)?);
            state.runtime=Some(device.runtime.handle().clone());
        }
        let rem=budget.checked_sub(start.elapsed()).ok_or("timeout")?;
        device.runtime.block_on(async {
            tokio::time::timeout(rem,async {if named {names(&mut state,rem).await} else {read(&mut state,rem).await}}).await.map_err(|_|"timeout")?.map_err(str::to_owned)
        })
    });
    match answer {Ok(s)=>c_string(s),Err(reason)=>error(&reason)}
}
#[no_mangle]
pub extern "C" fn flight_context_new()->*mut FlightContext {Box::into_raw(Box::new(FlightContext(Mutex::default())))}
/// # Safety
/// Single owner, called only once, before disposing of the paired device.
#[no_mangle]
pub unsafe extern "C" fn flight_context_free(ctx:*mut FlightContext){
    if ctx.is_null(){return}
    let mut ctx=unsafe{Box::from_raw(ctx)};
    let state=ctx.0.get_mut().unwrap_or_else(|e|e.into_inner());
    if let (Some(ax),Some(runtime))=(state.ax.take(),state.runtime.take()) {
        let _=with_room(move || {
            runtime.block_on(release_reader(ax));
            Ok(())
        });
    }
}
/// # Safety
/// Both handles are live and for the same connection. One read at a time.
/// Inputs may run on another thread meanwhile.
#[no_mangle]
pub unsafe extern "C" fn flight_context_read(ctx:*mut FlightContext,dev:*mut RRDevice,ms:u32)->*mut c_char{
    unsafe{fetch(ctx,dev,ms,false)}
}
/// The names of the controls in the app in front, for the AI on this phone.
/// # Safety
/// As for flight_context_read.
#[no_mangle]
pub unsafe extern "C" fn flight_context_names(ctx:*mut FlightContext,dev:*mut RRDevice,ms:u32)->*mut c_char{
    unsafe{fetch(ctx,dev,ms,true)}
}
/// iOS's helper that knows the app in front can hang until it is started
/// again. Ends it. iOS starts a new one with the next question, on the same
/// port. False when it wasn't found or didn't end.
/// # Safety
/// The device is live.
#[no_mangle]
pub unsafe extern "C" fn flight_context_heal(dev:*mut RRDevice)->bool{
    let Some(device)=(unsafe{dev.as_ref()}) else {return false};
    super::flight_names::ask(device,4000,|mut handle,mut handshake| async move {
        let mut apps=AppServiceClient::connect_rsd(&mut handle,&mut handshake).await.ok()?;
        let helper=apps.list_processes().await.ok()?.into_iter().find(|p|p.executable_url.as_ref().is_some_and(|url|url.relative.ends_with("/AccessibilityAudit.framework/Support/axauditd")))?;
        apps.send_signal(helper.pid,9).await.ok()?;
        Some(())
    }).is_some()
}

/// Reopen the local touch channel and resolve the current screen without
/// dispatching input. Never keep a channel with an interrupted lookup.
/// # Safety
/// The device and its stop flag stay live until the call returns.
#[no_mangle]
pub unsafe extern "C" fn flight_refresh_touch(dev:*mut RRDevice)->bool {
    let Some(device)=(unsafe{dev.as_ref()}) else {return false};
    with_room(|| {
        let mut locked=device.link.lock().unwrap_or_else(|e|e.into_inner());
        let link=&mut *locked;
        if link.stop.raised() || !link.fingers.is_empty() {return Ok(false)}
        link.hid=None;
        link.touchscreen=None;
        let surface=device.runtime.block_on(async {
            tokio::time::timeout(Duration::from_secs(3),async {
                link.hid=Some(UniversalHidServiceClient::connect_rsd(&mut link.handle,&mut link.handshake).await.ok()?);
                find_touchscreen(link).await
            }).await.ok().flatten()
        });
        if surface.is_none() || link.stop.raised() {
            link.hid=None;
            return Ok(false)
        }
        link.touchscreen=surface;
        Ok(true)
    }).unwrap_or(false)
}

/// Opens the touch and key channels before the first action needs them. Sends
/// no input. An action opens whatever is still missing itself.
/// # Safety
/// The device is live.
#[no_mangle]
pub unsafe extern "C" fn flight_warm(dev:*mut RRDevice)->bool {
    let Some(device)=(unsafe{dev.as_ref()}) else {return false};
    with_room(|| {
        let mut link=device.link.lock().unwrap_or_else(|e|e.into_inner());
        if link.stop.raised() {return Err("stopped".into())}
        let link=&mut *link;
        device.runtime.block_on(async {
            tokio::time::timeout(Duration::from_millis(1500),async {
                if link.hid.is_none() {link.hid=UniversalHidServiceClient::connect_rsd(&mut link.handle,&mut link.handshake).await.ok();}
                if link.hid.is_some() && link.touchscreen.is_none() {link.touchscreen=find_touchscreen(link).await;}
                if link.keys.is_none() {link.keys=IndigoHidClient::connect_rsd(&mut link.handle,&mut link.handshake).await.ok();}
                link.hid.is_some() && link.touchscreen.is_some() && link.keys.is_some()
            }).await.map_err(|_|"timeout".to_owned())
        })
    }).unwrap_or(false)
}
