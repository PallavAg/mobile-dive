//! Stands between the phone, which connects over TLS during a call, and the
//! agents on this computer, which connect to a socket only this user can open.
//! Every message is one line of JSON.
//!
//! To the phone: task (id, text), more (id, text), stop (id).
//! From the phone: said (id, text), waiting (id, text), note (text), and done
//! (id, reason, text, and how many additions it took in).
use crate::identity::{folder, Identity};
use serde_json::{json, Value};
use std::{
    collections::VecDeque,
    io,
    net::IpAddr,
    os::unix::fs::PermissionsExt,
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
}
#[derive(Default)]
struct State {
    phone: Option<(u64, Sender)>,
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
    /// Gives the phone the next task if it is free.
    fn advance(&mut self) {
        while self.running.is_none() && self.phone.is_some() {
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
        if state.phone.is_none() && !wait {
            return Err(NO_CALL.into());
        }
        if state.queue.len() >= LONGEST_QUEUE {
            return Err("Too many tasks are waiting.".into());
        }
        let ticket = state.next();
        let why = if state.phone.is_none() { Some(NO_CALL) } else if state.running.is_some() { Some("Another task is still running. This one is next in line.") } else { None };
        if let Some(why) = why {
            let _ = client.send(json!({"type": "queued", "text": why}));
        }
        state.queue.push_back(Job { ticket, client: client.clone(), text, added: Vec::new() });
        state.advance();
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
    fn stop(&self, ticket: u64) {
        let mut state = self.state();
        state.queue.retain(|job| job.ticket != ticket);
        if let Some((id, _)) = state.running.take_if(|(_, job)| job.ticket == ticket) {
            state.tell_phone(json!({"type": "stop", "id": id}));
            state.advance();
        }
    }
    fn from_phone(&self, message: Value) {
        let mut state = self.state();
        if message["type"] == "note" {
            let Some(text) = message["text"].as_str() else { return };
            return state.note(text);
        }
        let Some((id, job)) = &state.running else { return };
        if message["id"].as_u64() != Some(*id) {
            return;
        }
        if message["type"] != "done" {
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
    fn phone_arrived(&self, sender: Sender) -> u64 {
        self.phone_left(None);
        let mut state = self.state();
        let id = state.next();
        state.phone = Some((id, sender));
        state.advance();
        id
    }
    fn phone_left(&self, which: Option<u64>) {
        let mut state = self.state();
        if which.is_some() && state.phone.as_ref().map(|p| p.0) != which {
            return;
        }
        state.phone = None;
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

pub async fn serve(bind: Option<IpAddr>, port: u16) -> io::Result<()> {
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
    run(listener, local, TlsAcceptor::from(Arc::new(config)), identity).await
}

async fn run(listener: TcpListener, local: UnixListener, tls: TlsAcceptor, identity: Arc<Identity>) -> io::Result<()> {
    let hub = Hub::default();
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
                        Ok::<_, io::Error>(known.then_some(line))
                    };
                    if let Ok(Ok(Some(line))) = tokio::time::timeout(Duration::from_secs(8), greeting).await {
                        let _ = phone(line, hub).await;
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

async fn phone(mut line: Line, hub: Hub) -> io::Result<()> {
    line.send(&json!({"type": "welcome"})).await?;
    let (sender, mut queue) = mpsc::unbounded_channel();
    let me = hub.phone_arrived(sender);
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
                            let (phone, busy, waiting, notes) = { let state = hub.state(); (state.phone.is_some(), state.running.is_some(), state.queue.len(), state.notes.len()) };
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
        let (mine, theirs) = pair();
        tokio::spawn(phone(theirs, hub.clone()));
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
