//! Stands between the phone, which connects over TLS during a call, and the
//! agents on this computer, which connect to a socket only this user can open.
//! Every message is one line of JSON.
//!
//! To the phone: start, hangup, task (id, text), more (id, text), stop (id) and
//! answer (id, ask, yes).
//! From the phone: call (on), failed (text), said (id, text), waiting (id, text, and
//! ask when the agent may answer), note (text), and done (id, reason, text, and how
//! many additions it took in).
use crate::identity::{folder, Identity};
use serde_json::{json, Value};
use std::{
    collections::VecDeque,
    io,
    net::IpAddr,
    os::unix::fs::PermissionsExt,
    process::Stdio,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncBufReadExt, AsyncRead, AsyncWrite, AsyncWriteExt, BufReader},
    net::{TcpListener, UnixListener, UnixStream},
    sync::mpsc,
};
use tokio_rustls::{rustls, TlsAcceptor};

const LONGEST: usize = 64 * 1024;
/// What fits in one message to Skydive, with room for the phone's own words.
pub const LONGEST_TASK: usize = 3200;
const LONGEST_QUEUE: usize = 20;
const NO_CALL: &str = "No call is running on the iPhone. The owner has to start one in Mobile Dive, with Settings > Agents turned on.";

pub struct Line {
    reader: BufReader<Box<dyn AsyncRead + Send + Unpin>>,
    writer: Box<dyn AsyncWrite + Send + Unpin>,
    /// Kept here, so that a read dropped halfway loses nothing.
    partial: Vec<u8>,
}
impl Line {
    fn new<S: AsyncRead + AsyncWrite + Send + 'static>(stream: S) -> Self {
        let (reader, writer) = tokio::io::split(stream);
        Self { reader: BufReader::new(Box::new(reader)), writer: Box::new(writer), partial: Vec::new() }
    }
    pub async fn connect() -> io::Result<Self> {
        let stream = UnixStream::connect(folder()?.join("socket"))
            .await
            .map_err(|_| io::Error::other("nothing is listening. Run dive serve first, with agents on."))?;
        Ok(Self::new(stream))
    }
    /// None at the end.
    pub async fn next(&mut self) -> io::Result<Option<Value>> {
        loop {
            let chunk = self.reader.fill_buf().await?;
            if chunk.is_empty() {
                return Ok(None);
            }
            let end = chunk.iter().position(|b| *b == b'\n');
            let used = end.map_or(chunk.len(), |i| i + 1);
            self.partial.extend_from_slice(&chunk[..used]);
            self.reader.consume(used);
            if self.partial.len() > LONGEST {
                return Err(io::Error::other("a message was too long"));
            }
            if end.is_some() {
                let line = std::mem::take(&mut self.partial);
                return serde_json::from_slice(&line).map(Some).map_err(io::Error::other);
            }
        }
    }
    pub async fn send(&mut self, message: &Value) -> io::Result<()> {
        self.writer.write_all(format!("{message}\n").as_bytes()).await?;
        self.writer.flush().await
    }
}

type Sender = mpsc::UnboundedSender<Value>;
/// What one agent asked for, and everything it added since.
struct Job {
    ticket: u64,
    client: Sender,
    text: String,
    added: Vec<String>,
    /// Stays in line when no call can be started.
    wait: bool,
    /// What Skydive asked and this agent may answer.
    question: Option<String>,
    /// A shell command ended to pass the question on. The next one takes over.
    parked: Option<u64>,
}
/// How long a task without an agent waits for one. Skydive takes silence for a no
/// after 90 seconds.
const PARKED: Duration = Duration::from_secs(if cfg!(test) { 1 } else { 120 });
/// How long the phone may be away while a call starts.
const GONE: Duration = Duration::from_secs(if cfg!(test) { 1 } else { 10 });

#[derive(Default)]
struct State {
    phone: Option<(u64, Sender)>,
    /// Whether a call is up, and whether the owner lets agents start one.
    call: bool,
    starts: bool,
    /// A command that opens Mobile Dive on the phone.
    wake: Option<String>,
    starting: bool,
    failure: Option<String>,
    /// The only task that wanted the call was cancelled while it was starting.
    dropped: bool,
    /// One task at a time, because there is one screen. The number is the phone's.
    running: Option<(u64, Job)>,
    queue: VecDeque<Job>,
    /// From the owner, for whichever agent looks next.
    notes: VecDeque<String>,
    readers: Vec<(u64, Sender)>,
    count: u64,
}
impl State {
    fn next(&mut self) -> u64 {
        self.count += 1;
        self.count
    }
    fn tell_phone(&self, message: Value) -> bool {
        self.phone.as_ref().is_some_and(|(_, phone)| phone.send(message).is_ok())
    }
    /// Ends a call that is still starting. The phone connects again afterwards, so
    /// nothing it still says about this one counts for the next.
    fn call_off(&mut self) {
        self.tell_phone(json!({"type": "hangup"}));
        self.phone = None;
        self.failure = Some("The call was cancelled.".into());
    }
    /// Gives the phone the next task if it is free.
    fn advance(&mut self) {
        while self.running.is_none() && self.call {
            let Some(job) = self.queue.pop_front() else { return };
            let id = self.next();
            if !self.tell_phone(json!({"type": "task", "id": id, "text": job.text})) {
                self.queue.push_front(job);
                return;
            }
            let _ = job.client.send(json!({"type": "started"}));
            while let Some(note) = self.notes.pop_front() {
                let _ = job.client.send(json!({"type": "note", "text": note}));
            }
            self.running = Some((id, job));
        }
    }
}
fn fits(text: &str) -> Result<String, String> {
    let text = text.trim();
    match text.len() {
        0 => Err("The task is empty.".into()),
        n if n > LONGEST_TASK => Err(format!("The task is too long. Keep it under {LONGEST_TASK} bytes.")),
        _ => Ok(text.into()),
    }
}

#[derive(Clone, Default)]
struct Hub(Arc<Mutex<State>>);
impl Hub {
    fn state(&self) -> std::sync::MutexGuard<'_, State> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }
    /// `wait` also waits for a call to start.
    fn begin(&self, text: &str, wait: bool, client: &Sender) -> Result<u64, String> {
        let text = fits(text)?;
        let mut state = self.state();
        let start = !state.call && (state.wake.is_some() || state.starts);
        if !state.call && !wait && !start {
            return Err(NO_CALL.into());
        }
        if state.queue.len() >= LONGEST_QUEUE {
            return Err("Too many tasks are waiting.".into());
        }
        let ticket = state.next();
        let why = if start { Some("Starting a call on the iPhone.") } else if !state.call { Some(NO_CALL) } else if state.running.is_some() { Some("Another task is still running. This one is next in line.") } else { None };
        if let Some(why) = why {
            let _ = client.send(json!({"type": "queued", "text": why}));
        }
        state.queue.push_back(Job { ticket, client: client.clone(), text, added: Vec::new(), wait, question: None, parked: None });
        state.advance();
        if start && !std::mem::replace(&mut state.starting, true) {
            tokio::spawn(self.clone().start());
        }
        Ok(ticket)
    }
    /// Adds to a task that is waiting or running. Without a ticket, the running one.
    fn add(&self, ticket: Option<u64>, text: &str) -> Result<(), String> {
        let text = fits(text)?;
        let mut state = self.state();
        if let Some(job) = state.queue.iter_mut().find(|job| Some(job.ticket) == ticket) {
            let whole = format!("{}\n\n{text}", job.text);
            job.text = fits(&whole)?;
            return Ok(());
        }
        let phone = state.phone.as_ref().map(|p| p.1.clone());
        let Some((id, job)) = state.running.as_mut().filter(|(_, job)| ticket.is_none_or(|t| t == job.ticket)) else {
            return Err("No task is running.".into());
        };
        if job.added.len() >= LONGEST_QUEUE {
            return Err("Too much was added to this task.".into());
        }
        if let Some(phone) = phone {
            let _ = phone.send(json!({"type": "more", "id": *id, "text": text}));
        }
        job.added.push(text);
        Ok(())
    }
    /// An agent's yes or no. Without a ticket, for the running task, which the one
    /// who answers takes over if nobody has it. Returns its ticket then.
    fn answer(&self, ticket: Option<u64>, message: &Value, client: &Sender) -> Result<Option<u64>, String> {
        let none = || "Skydive isn't waiting for an answer from you.".to_string();
        let yes = message["yes"].as_bool().ok_or("Answer yes or no.")?;
        let mut state = self.state();
        let phone = state.phone.as_ref().map(|p| p.1.clone()).ok_or_else(none)?;
        let (id, job) = state.running.as_mut().filter(|(_, job)| ticket.is_none_or(|t| t == job.ticket)).ok_or_else(none)?;
        // A late answer isn't one to the next question.
        let question = job.question.take_if(|q| message["ask"].as_str().is_none_or(|ask| ask == q)).ok_or_else(none)?;
        let _ = phone.send(json!({"type": "answer", "id": *id, "ask": question, "yes": yes}));
        Ok(job.parked.take().map(|_| {
            job.client = client.clone();
            job.ticket
        }))
    }
    /// Keeps a task whose agent left to decide on a question.
    fn park(&self, ticket: u64) {
        let mut state = self.state();
        let mark = state.next();
        let Some((_, job)) = state.running.as_mut().filter(|(_, job)| job.ticket == ticket) else { return };
        job.parked = Some(mark);
        let hub = self.clone();
        tokio::spawn(async move {
            tokio::time::sleep(PARKED).await;
            let left = hub.state().running.as_ref().is_some_and(|(_, job)| job.parked == Some(mark));
            if left {
                hub.stop(ticket);
            }
        });
    }
    async fn start(self) {
        let why = loop {
            let result = self.call_phone().await;
            let mut state = self.state();
            // Another task arrived before the cancelled start was over.
            if std::mem::take(&mut state.dropped) && result.is_err() && !state.queue.is_empty() {
                continue;
            }
            state.starting = false;
            match result {
                Ok(()) => return,
                Err(why) => break why,
            }
        };
        let mut state = self.state();
        // The ones that can wait do, for the owner to start a call.
        for job in std::mem::take(&mut state.queue) {
            if job.wait {
                let _ = job.client.send(json!({"type": "queued", "text": why}));
                state.queue.push_back(job);
            } else {
                let _ = job.client.send(json!({"type": "done", "reason": "refused", "text": why}));
            }
        }
    }
    async fn call_phone(&self) -> Result<(), String> {
        let (here, wake) = {
            let mut state = self.state();
            state.failure = None;
            (state.phone.is_some(), state.wake.clone())
        };
        if !here {
            if let Some(wake) = wake {
                let run = tokio::process::Command::new("sh").args(["-c", &wake]).stdin(Stdio::null()).kill_on_drop(true).output();
                match tokio::time::timeout(Duration::from_secs(90), run).await {
                    Ok(Ok(out)) if out.status.success() => {}
                    _ => return Err("Mobile Dive couldn't be opened on the iPhone. It may be locked or out of reach.".into()),
                }
            }
            self.until(Duration::from_secs(20), |state| state.phone.is_some())
                .await
                .map_err(|_| "Mobile Dive opened but didn't connect. Check Settings > Agents > Let agents start calls.".to_string())?;
        }
        if !self.state().tell_phone(json!({"type": "start"})) {
            return Err(NO_CALL.into());
        }
        // It reconnects once when the call begins. Longer than that, it was closed.
        let mut seen = tokio::time::Instant::now();
        self.until(Duration::from_secs(120), |state| {
            if state.phone.is_some() {
                seen = tokio::time::Instant::now();
            }
            state.call || seen.elapsed() > GONE
        })
        .await?;
        if self.state().call { Ok(()) } else { Err("Mobile Dive was closed while the call was starting.".into()) }
    }
    async fn until(&self, limit: Duration, mut ready: impl FnMut(&State) -> bool) -> Result<(), String> {
        let end = tokio::time::Instant::now() + limit;
        while tokio::time::Instant::now() < end {
            {
                let mut state = self.state();
                if let Some(why) = state.failure.take() {
                    return Err(why);
                }
                if ready(&state) {
                    return Ok(());
                }
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        Err("The call didn't start in time.".into())
    }
    fn hang_up(&self) -> bool {
        let mut state = self.state();
        if state.starting && !state.call {
            state.call_off();
            return true;
        }
        state.call && state.tell_phone(json!({"type": "hangup"}))
    }
    fn stop(&self, ticket: u64) {
        let mut state = self.state();
        state.queue.retain(|job| job.ticket != ticket);
        if let Some((id, _)) = state.running.take_if(|(_, job)| job.ticket == ticket) {
            state.tell_phone(json!({"type": "stop", "id": id}));
            state.advance();
        } else if state.starting && !state.call && state.queue.is_empty() && !state.dropped {
            state.dropped = true;
            state.call_off();
        }
    }
    fn from_phone(&self, message: Value) {
        let mut state = self.state();
        if message["type"] == "call" {
            state.call = message["on"] == true;
            return state.advance();
        }
        if message["type"] == "failed" {
            state.failure = Some(message["text"].as_str().unwrap_or("The call didn't start.").into());
            return;
        }
        if message["type"] == "note" {
            let Some(text) = message["text"].as_str() else { return };
            return state.note(text);
        }
        let Some((id, job)) = &mut state.running else { return };
        if message["id"].as_u64() != Some(*id) {
            return;
        }
        if message["type"] != "done" {
            job.question = message["ask"].as_str().map(String::from);
            let _ = job.client.send(message);
            return;
        }
        let Some((_, mut job)) = state.running.take() else { return };
        // Something was added just as the phone finished. It goes on with that.
        let heard = message["added"].as_u64().unwrap_or(0) as usize;
        if message["reason"] == "end" && heard < job.added.len() {
            let rest = job.added.split_off(heard).join("\n\n");
            job.text = rest.chars().take(LONGEST_TASK / 4).collect();
            job.added.clear();
            state.queue.push_front(job);
        } else {
            let _ = job.client.send(message);
        }
        state.advance();
    }
    fn phone_arrived(&self, sender: Sender, hello: &Value) -> u64 {
        self.phone_left(None);
        let mut state = self.state();
        let id = state.next();
        state.phone = Some((id, sender));
        state.call = hello["call"] == true;
        state.starts = hello["starts"] == true;
        state.advance();
        id
    }
    fn phone_left(&self, which: Option<u64>) {
        let mut state = self.state();
        if which.is_some() && state.phone.as_ref().map(|p| p.0) != which {
            return;
        }
        state.phone = None;
        state.call = false;
        state.starts = false;
        if let Some((id, job)) = state.running.take() {
            let _ = job.client.send(json!({"type": "done", "id": id, "reason": "lost", "text": "The call on the iPhone ended."}));
        }
    }
    /// Everything the owner said since the last look. Later ones arrive one by one.
    fn read(&self, client: &Sender, stay: bool) -> u64 {
        let mut state = self.state();
        let me = state.next();
        let notes: Vec<String> = state.notes.drain(..).collect();
        let none = notes.is_empty();
        let _ = client.send(json!({"type": "notes", "notes": notes}));
        if stay && none {
            state.readers.push((me, client.clone()));
        }
        me
    }
    fn forget(&self, reader: u64) {
        self.state().readers.retain(|r| r.0 != reader);
    }
}
impl State {
    /// To the agent at work, or one that waits for it, or the next one to look.
    fn note(&mut self, text: &str) {
        if let Some((_, job)) = &self.running {
            if job.client.send(json!({"type": "note", "text": text})).is_ok() {
                return;
            }
        }
        while let Some((_, reader)) = self.readers.pop() {
            if reader.send(json!({"type": "notes", "notes": [text]})).is_ok() {
                return;
            }
        }
        if self.notes.len() >= LONGEST_QUEUE {
            self.notes.pop_front();
        }
        self.notes.push_back(text.into());
    }
}

pub async fn serve(bind: Option<IpAddr>, port: u16, wake: Option<String>) -> io::Result<()> {
    let folder = folder()?;
    let identity = Arc::new(Identity::load(&folder)?);
    let config = rustls::ServerConfig::builder_with_provider(Arc::new(rustls::crypto::aws_lc_rs::default_provider()))
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(io::Error::other)?
        .with_no_client_auth()
        .with_single_cert(
            vec![identity.certificate.clone().into()],
            rustls::pki_types::PrivatePkcs8KeyDer::from(identity.key.clone()).into(),
        )
        .map_err(io::Error::other)?;
    let path = folder.join("socket");
    if UnixStream::connect(&path).await.is_ok() {
        return Err(io::Error::other("already running"));
    }
    let _ = std::fs::remove_file(&path);
    let local = UnixListener::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    let listener = crate::relay::listen(bind, port).map_err(|e| crate::busy(port, e))?;
    listener.set_nonblocking(true)?;
    let listener = TcpListener::from_std(listener)?;
    println!("Agents on {}", listener.local_addr()?);
    run(listener, local, TlsAcceptor::from(Arc::new(config)), identity, wake).await
}

async fn run(listener: TcpListener, local: UnixListener, tls: TlsAcceptor, identity: Arc<Identity>, wake: Option<String>) -> io::Result<()> {
    let hub = Hub::default();
    hub.state().wake = wake;
    // Strangers who connect and say nothing can't use up every socket.
    let places = Arc::new(tokio::sync::Semaphore::new(16));
    loop {
        tokio::select! {
            arrived = listener.accept() => {
                let Ok((stream, _)) = arrived else { tokio::time::sleep(Duration::from_millis(100)).await; continue };
                let Ok(place) = places.clone().try_acquire_owned() else { continue };
                let (hub, tls, identity) = (hub.clone(), tls.clone(), identity.clone());
                tokio::spawn(async move {
                    let _place = place;
                    let _ = stream.set_nodelay(true);
                    let greeting = async {
                        let mut line = Line::new(tls.accept(stream).await?);
                        let hello = line.next().await?.unwrap_or(Value::Null);
                        let known = hello["type"] == "hello" && identity.admits(hello["token"].as_str().unwrap_or(""));
                        Ok::<_, io::Error>(known.then_some((line, hello)))
                    };
                    if let Ok(Ok(Some((line, hello)))) = tokio::time::timeout(Duration::from_secs(8), greeting).await {
                        let _ = phone(line, hello, hub).await;
                    }
                });
            }
            arrived = local.accept() => {
                let Ok((stream, _)) = arrived else { tokio::time::sleep(Duration::from_millis(100)).await; continue };
                tokio::spawn(client(Line::new(stream), hub.clone()));
            }
        }
    }
}

async fn phone(mut line: Line, hello: Value, hub: Hub) -> io::Result<()> {
    line.send(&json!({"type": "welcome"})).await?;
    let (sender, mut queue) = mpsc::unbounded_channel();
    let me = hub.phone_arrived(sender, &hello);
    println!("The iPhone is connected");
    let result = async {
        loop {
            tokio::select! {
                message = queue.recv() => match message {
                    Some(message) => line.send(&message).await?,
                    None => return Ok(()),
                },
                // The phone says something at least every 10 seconds.
                message = tokio::time::timeout(Duration::from_secs(35), line.next()) => match message {
                    Ok(Ok(Some(message))) => hub.from_phone(message),
                    Ok(Ok(None)) | Err(_) => return Ok(()),
                    Ok(Err(e)) => return Err(e),
                },
            }
        }
    }
    .await;
    hub.phone_left(Some(me));
    println!("The iPhone left");
    result
}

async fn client(mut line: Line, hub: Hub) -> io::Result<()> {
    let (sender, mut queue) = mpsc::unbounded_channel::<Value>();
    let (mut task, mut reader) = (None, None);
    let result = async {
        loop {
            tokio::select! {
                Some(message) = queue.recv() => {
                    if message["type"] == "done" {
                        task = None;
                    }
                    line.send(&message).await?;
                }
                message = line.next() => {
                    let Some(message) = message? else { return Ok(()) };
                    match message["type"].as_str() {
                        Some("status") => {
                            let (phone, busy, waiting, notes) = { let state = hub.state(); (state.call, state.running.is_some(), state.queue.len(), state.notes.len()) };
                            line.send(&json!({"type": "status", "phone": phone, "busy": busy, "waiting": waiting, "notes": notes})).await?;
                        }
                        Some("task") => match hub.begin(message["text"].as_str().unwrap_or(""), message["wait"] == true, &sender) {
                            Ok(id) => task = Some(id),
                            Err(why) => line.send(&json!({"type": "done", "reason": "refused", "text": why})).await?,
                        },
                        // To its own task, or from a shell to whatever is running.
                        Some("more") => {
                            let result = hub.add(task, message["text"].as_str().unwrap_or(""));
                            line.send(&json!({"type": "added", "ok": result.is_ok(), "text": result.err()})).await?;
                        }
                        Some("answer") => {
                            let result = hub.answer(task, &message, &sender);
                            let mine = matches!(result, Ok(Some(_)));
                            if let Ok(Some(id)) = result {
                                task = Some(id);
                            }
                            line.send(&json!({"type": "added", "ok": result.is_ok(), "mine": mine, "text": result.err()})).await?;
                        }
                        Some("leave") => if let Some(id) = task.take() {
                            hub.park(id);
                        },
                        Some("hangup") => {
                            let ok = hub.hang_up();
                            line.send(&json!({"type": "added", "ok": ok, "text": (!ok).then_some("No call is running.")})).await?;
                        }
                        Some("read") => reader = Some(hub.read(&sender, message["wait"] == true)),
                        Some("stop") => {
                            if let Some(id) = task.take() {
                                hub.stop(id);
                            }
                            line.send(&json!({"type": "done", "reason": "stopped"})).await?;
                        }
                        _ => {}
                    }
                }
            }
        }
    }
    .await;
    // An agent that left can't read the answer, so the phone stops too.
    if let Some(id) = task {
        hub.stop(id);
    }
    if let Some(id) = reader {
        hub.forget(id);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pair() -> (Line, Line) {
        let (a, b) = tokio::io::duplex(1 << 16);
        (Line::new(a), Line::new(b))
    }
    async fn take(line: &mut Line) -> Value {
        tokio::time::timeout(Duration::from_secs(2), line.next()).await.unwrap().unwrap().unwrap()
    }
    async fn joined(hub: &Hub) -> Line {
        arrived(hub, json!({"call": true})).await
    }
    async fn arrived(hub: &Hub, hello: Value) -> Line {
        let (mine, theirs) = pair();
        tokio::spawn(phone(theirs, hello, hub.clone()));
        let mut mine = mine;
        assert_eq!(take(&mut mine).await["type"], "welcome");
        mine
    }
    fn agent(hub: &Hub) -> Line {
        let (mine, theirs) = pair();
        tokio::spawn(client(theirs, hub.clone()));
        mine
    }

    #[tokio::test]
    async fn a_task_goes_to_the_phone_and_its_answers_come_back() {
        let hub = Hub::default();
        let (mut one, mut two) = (agent(&hub), agent(&hub));
        one.send(&json!({"type": "task", "text": "x"})).await.unwrap();
        assert_eq!(take(&mut one).await["text"], NO_CALL);
        let mut phone = joined(&hub).await;
        for bad in ["  ".to_string(), "x".repeat(LONGEST_TASK + 1)] {
            one.send(&json!({"type": "task", "text": bad})).await.unwrap();
            assert_eq!(take(&mut one).await["reason"], "refused");
        }
        one.send(&json!({"type": "task", "text": "open Calculator"})).await.unwrap();
        let task = take(&mut phone).await;
        assert_eq!(task["text"], "open Calculator");
        assert_eq!(take(&mut one).await["type"], "started");
        two.send(&json!({"type": "task", "text": "y"})).await.unwrap();
        assert_eq!(take(&mut two).await["type"], "queued");
        phone.send(&json!({"type": "said", "id": 999, "text": "for nobody"})).await.unwrap();
        phone.send(&json!({"type": "said", "id": task["id"], "text": "It is open"})).await.unwrap();
        phone.send(&json!({"type": "done", "id": task["id"], "reason": "end"})).await.unwrap();
        assert_eq!(take(&mut one).await["text"], "It is open");
        assert_eq!(take(&mut one).await["reason"], "end");
        // The other agent's task follows by itself.
        assert_eq!(take(&mut phone).await["text"], "y");
        assert_eq!(take(&mut two).await["type"], "started");
    }

    #[tokio::test]
    async fn more_reaches_the_task_wherever_it_is() {
        let hub = Hub::default();
        let (mut one, mut shell) = (agent(&hub), agent(&hub));
        shell.send(&json!({"type": "more", "text": "x"})).await.unwrap();
        assert_eq!(take(&mut shell).await["ok"], false);
        // Waits for a call, and grows while it waits.
        one.send(&json!({"type": "task", "text": "a", "wait": true})).await.unwrap();
        assert_eq!(take(&mut one).await["type"], "queued");
        one.send(&json!({"type": "more", "text": "b"})).await.unwrap();
        assert_eq!(take(&mut one).await["ok"], true);
        let mut phone = joined(&hub).await;
        let task = take(&mut phone).await;
        assert_eq!(task["text"], "a\n\nb");
        assert_eq!(take(&mut one).await["type"], "started");
        shell.send(&json!({"type": "more", "text": "c"})).await.unwrap();
        assert_eq!(take(&mut shell).await["ok"], true);
        let more = take(&mut phone).await;
        assert!(more["type"] == "more" && more["text"] == "c" && more["id"] == task["id"]);
        // The phone finished before it heard the last addition.
        one.send(&json!({"type": "more", "text": "d"})).await.unwrap();
        take(&mut one).await;
        take(&mut phone).await;
        phone.send(&json!({"type": "done", "id": task["id"], "reason": "end", "added": 1})).await.unwrap();
        let again = take(&mut phone).await;
        assert!(again["type"] == "task" && again["text"] == "d");
        assert_eq!(take(&mut one).await["type"], "started");
        phone.send(&json!({"type": "done", "id": again["id"], "reason": "end", "added": 0})).await.unwrap();
        assert_eq!(take(&mut one).await["reason"], "end");
    }

    #[tokio::test]
    async fn a_task_can_start_the_call() {
        let hub = Hub::default();
        let mut one = agent(&hub);
        // Open, but the owner doesn't let agents start calls.
        let phone = arrived(&hub, json!({"call": false, "starts": false})).await;
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        assert_eq!(take(&mut one).await["text"], NO_CALL);
        drop(phone);
        let mut phone = arrived(&hub, json!({"call": false, "starts": true})).await;
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        assert_eq!(take(&mut one).await["type"], "queued");
        assert_eq!(take(&mut phone).await["type"], "start");
        phone.send(&json!({"type": "failed", "text": "Sign in first."})).await.unwrap();
        let why = take(&mut one).await;
        assert!(why["reason"] == "refused" && why["text"] == "Sign in first.");
        one.send(&json!({"type": "task", "text": "b"})).await.unwrap();
        assert_eq!(take(&mut one).await["type"], "queued");
        assert_eq!(take(&mut phone).await["type"], "start");
        phone.send(&json!({"type": "call", "on": true})).await.unwrap();
        assert_eq!(take(&mut phone).await["text"], "b");
        assert_eq!(take(&mut one).await["type"], "started");
        let mut shell = agent(&hub);
        shell.send(&json!({"type": "hangup"})).await.unwrap();
        assert_eq!(take(&mut shell).await["ok"], true);
        assert_eq!(take(&mut phone).await["type"], "hangup");
    }

    #[tokio::test]
    async fn a_call_that_is_starting_can_be_cancelled() {
        let hub = Hub::default();
        let ready = || json!({"call": false, "starts": true});
        let (mut one, mut two, mut shell) = (agent(&hub), agent(&hub), agent(&hub));
        let mut phone = arrived(&hub, ready()).await;
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        take(&mut one).await;
        assert_eq!(take(&mut phone).await["type"], "start");
        one.send(&json!({"type": "stop"})).await.unwrap();
        assert_eq!(take(&mut phone).await["type"], "hangup");
        // The next task starts a call of its own, and at once.
        two.send(&json!({"type": "task", "text": "b"})).await.unwrap();
        assert_eq!(take(&mut two).await["type"], "queued");
        let mut phone = arrived(&hub, ready()).await;
        assert_eq!(take(&mut phone).await["type"], "start");
        // Hanging up works before the call is up, too.
        shell.send(&json!({"type": "hangup"})).await.unwrap();
        assert_eq!(take(&mut shell).await["ok"], true);
        assert_eq!(take(&mut phone).await["type"], "hangup");
        assert_eq!(take(&mut two).await["text"], "The call was cancelled.");
        // A phone that closes the app meanwhile doesn't keep anyone waiting.
        let mut phone = arrived(&hub, ready()).await;
        two.send(&json!({"type": "task", "text": "c"})).await.unwrap();
        assert_eq!(take(&mut two).await["type"], "queued");
        assert_eq!(take(&mut phone).await["type"], "start");
        drop(phone);
        assert_eq!(take(&mut two).await["reason"], "refused");
        assert!(!hub.state().starting);
    }

    #[tokio::test]
    async fn the_phone_is_woken_when_it_is_away() {
        let hub = Hub::default();
        let mark = std::env::temp_dir().join(format!("dive-wake-{}", std::process::id()));
        hub.state().wake = Some(format!("echo x >> '{}'", mark.display()));
        let (mut one, mut two) = (agent(&hub), agent(&hub));
        for line in [&mut one, &mut two] {
            line.send(&json!({"type": "task", "text": "a"})).await.unwrap();
            assert_eq!(take(line).await["type"], "queued");
        }
        tokio::time::sleep(Duration::from_millis(400)).await;
        // Once, also for two tasks.
        assert_eq!(std::fs::read_to_string(&mark).unwrap(), "x\n");
        std::fs::remove_file(&mark).unwrap();
        let mut phone = arrived(&hub, json!({"call": false, "starts": true})).await;
        assert_eq!(take(&mut phone).await["type"], "start");
        drop(phone);
        hub.state().wake = Some("exit 1".into());
        let other = Hub::default();
        other.state().wake = Some("exit 1".into());
        let (mut stays, mut goes) = (agent(&other), agent(&other));
        stays.send(&json!({"type": "task", "text": "a", "wait": true})).await.unwrap();
        goes.send(&json!({"type": "task", "text": "b"})).await.unwrap();
        take(&mut stays).await;
        take(&mut goes).await;
        assert_eq!(take(&mut stays).await["type"], "queued");
        assert_eq!(take(&mut goes).await["reason"], "refused");
    }

    #[tokio::test]
    async fn an_agent_answers_a_question_about_its_own_task() {
        let hub = Hub::default();
        let (mut one, mut shell) = (agent(&hub), agent(&hub));
        let mut phone = joined(&hub).await;
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        let id = take(&mut phone).await["id"].clone();
        assert_eq!(take(&mut one).await["type"], "started");
        // The owner keeps this one.
        phone.send(&json!({"type": "waiting", "id": id, "text": "Pay?"})).await.unwrap();
        assert!(take(&mut one).await["ask"].is_null());
        one.send(&json!({"type": "answer", "yes": true})).await.unwrap();
        assert_eq!(take(&mut one).await["ok"], false);
        let ask = |which: &str| json!({"type": "waiting", "id": id, "text": "Turn it on?", "ask": which});
        phone.send(&ask("q1")).await.unwrap();
        assert_eq!(take(&mut one).await["ask"], "q1");
        one.send(&json!({"type": "answer", "ask": "q0", "yes": true})).await.unwrap();
        assert_eq!(take(&mut one).await["ok"], false);
        one.send(&json!({"type": "answer", "ask": "q1", "yes": false})).await.unwrap();
        let reply = take(&mut one).await;
        assert!(reply["ok"] == true && reply["mine"] == false);
        let answer = take(&mut phone).await;
        assert!(answer["type"] == "answer" && answer["ask"] == "q1" && answer["yes"] == false);
        // Once is enough.
        one.send(&json!({"type": "answer", "yes": true})).await.unwrap();
        assert_eq!(take(&mut one).await["ok"], false);
        // A command ends with the question, and the next one takes the task over.
        phone.send(&ask("q2")).await.unwrap();
        take(&mut one).await;
        one.send(&json!({"type": "leave"})).await.unwrap();
        drop(one);
        tokio::time::sleep(Duration::from_millis(50)).await;
        shell.send(&json!({"type": "answer", "yes": true})).await.unwrap();
        assert_eq!(take(&mut shell).await["mine"], true);
        assert_eq!(take(&mut phone).await["yes"], true);
        phone.send(&json!({"type": "said", "id": id, "text": "On"})).await.unwrap();
        assert_eq!(take(&mut shell).await["text"], "On");
        tokio::time::sleep(PARKED).await;
        assert!(hub.state().running.is_some());
        // Nobody came back.
        phone.send(&ask("q3")).await.unwrap();
        take(&mut shell).await;
        shell.send(&json!({"type": "leave"})).await.unwrap();
        assert_eq!(take(&mut phone).await["type"], "stop");
        assert!(hub.state().running.is_none());
    }

    #[tokio::test]
    async fn notes_from_the_owner_find_an_agent() {
        let hub = Hub::default();
        let mut phone = joined(&hub).await;
        let note = |text: &str| json!({"type": "note", "text": text});
        phone.send(&note("first")).await.unwrap();
        tokio::time::sleep(Duration::from_millis(50)).await;
        let mut reader = agent(&hub);
        reader.send(&json!({"type": "read"})).await.unwrap();
        assert_eq!(take(&mut reader).await["notes"], json!(["first"]));
        // One that waits gets the next, and one that left gets nothing.
        let mut gone = agent(&hub);
        for line in [&mut reader, &mut gone] {
            line.send(&json!({"type": "read", "wait": true})).await.unwrap();
            assert_eq!(take(line).await["notes"], json!([]));
        }
        drop(gone);
        tokio::time::sleep(Duration::from_millis(50)).await;
        phone.send(&note("second")).await.unwrap();
        assert_eq!(take(&mut reader).await["notes"], json!(["second"]));
        // Kept for the next task, then straight to the one at work.
        phone.send(&note("third")).await.unwrap();
        tokio::time::sleep(Duration::from_millis(50)).await;
        let mut one = agent(&hub);
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        assert_eq!(take(&mut one).await["type"], "started");
        assert_eq!(take(&mut one).await["text"], "third");
        phone.send(&note("fourth")).await.unwrap();
        assert_eq!(take(&mut one).await["text"], "fourth");
    }

    #[tokio::test]
    async fn leaving_or_stopping_frees_the_phone() {
        let hub = Hub::default();
        let mut phone = joined(&hub).await;
        let mut one = agent(&hub);
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        let first = take(&mut phone).await;
        drop(one);
        let stop = take(&mut phone).await;
        assert!(stop["type"] == "stop" && stop["id"] == first["id"]);
        let mut two = agent(&hub);
        two.send(&json!({"type": "task", "text": "b"})).await.unwrap();
        take(&mut phone).await;
        two.send(&json!({"type": "stop"})).await.unwrap();
        assert_eq!(take(&mut two).await["type"], "started");
        assert_eq!(take(&mut two).await["reason"], "stopped");
        assert_eq!(take(&mut phone).await["type"], "stop");
        two.send(&json!({"type": "task", "text": "c"})).await.unwrap();
        take(&mut phone).await;
        assert_eq!(take(&mut two).await["type"], "started");
        drop(phone);
        assert_eq!(take(&mut two).await["reason"], "lost");
    }

    #[tokio::test]
    async fn a_second_connection_from_the_phone_replaces_the_first() {
        let hub = Hub::default();
        let _old = joined(&hub).await;
        let mut new = joined(&hub).await;
        tokio::time::sleep(Duration::from_millis(50)).await;
        let mut one = agent(&hub);
        one.send(&json!({"type": "task", "text": "a"})).await.unwrap();
        assert_eq!(take(&mut new).await["text"], "a");
    }
}
