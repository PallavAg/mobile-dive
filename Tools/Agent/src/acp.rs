//! The Agent Client Protocol (agentclientprotocol.com), version 1: JSON-RPC, one
//! message per line. Skydive is one agent with one screen, so every session
//! shares the call that is running on the phone.
use crate::hub::Line;
use serde_json::{json, Value};
use std::{collections::HashMap, io, time::Duration};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    sync::mpsc,
};

pub async fn run() -> io::Result<()> {
    let mut input = BufReader::new(tokio::io::stdin()).lines();
    let (out, mut queue) = mpsc::unbounded_channel::<Value>();
    let writer = tokio::spawn(async move {
        let mut output = tokio::io::stdout();
        while let Some(message) = queue.recv().await {
            if output.write_all(format!("{message}\n").as_bytes()).await.is_err() || output.flush().await.is_err() {
                break;
            }
        }
    });
    let mut agent = Agent { out, turns: HashMap::new(), sessions: 0 };
    while let Some(line) = input.next_line().await? {
        if let Ok(message) = serde_json::from_str::<Value>(&line) {
            agent.handle(message);
        }
    }
    // Ends the turn that is running, which stops the phone.
    drop(agent);
    let _ = writer.await;
    Ok(())
}

/// What reaches a turn that is running.
enum Word {
    Cancel,
    /// Another prompt for the same session, which corrects or adds to the task.
    More(Value, String),
    /// The client's decision about a question from Skydive.
    Answer(String, bool),
}
struct Turn {
    words: mpsc::UnboundedSender<Word>,
    work: tokio::task::JoinHandle<()>,
}
struct Agent {
    out: mpsc::UnboundedSender<Value>,
    turns: HashMap<String, Turn>,
    sessions: u64,
}
impl Drop for Agent {
    fn drop(&mut self) {
        self.turns.values().for_each(|turn| turn.work.abort());
    }
}

impl Agent {
    /// A reply to `session/request_permission`. Anything but a choice, such as an
    /// error, leaves the question to the owner.
    fn answered(&self, message: &Value) {
        let Some((session, ask)) = message["id"].as_str().and_then(|id| id.split_once('/')) else { return };
        let yes = match message["result"]["outcome"]["optionId"].as_str() {
            Some("yes") => true,
            Some("no") => false,
            _ => return,
        };
        if let Some(turn) = self.turns.get(session) {
            let _ = turn.words.send(Word::Answer(ask.into(), yes));
        }
    }
    fn handle(&mut self, message: Value) {
        let (id, params) = (message["id"].clone(), &message["params"]);
        let Some(method) = message["method"].as_str() else { return self.answered(&message) };
        let reply = match method {
            "initialize" => Ok(json!({
                "protocolVersion": 1,
                "agentCapabilities": {"loadSession": false, "promptCapabilities": {"image": false, "audio": false, "embeddedContext": true}},
                "agentInfo": {"name": "skydive-iphone", "title": "Skydive on iPhone", "version": env!("CARGO_PKG_VERSION")},
                "authMethods": [],
            })),
            "authenticate" => Ok(json!({})),
            "session/new" => {
                self.sessions += 1;
                Ok(json!({"sessionId": format!("iphone-{}-{}", std::process::id(), self.sessions)}))
            }
            "session/prompt" => {
                let session = params["sessionId"].as_str().unwrap_or("").to_string();
                let mut word = Word::More(id, words(&params["prompt"]));
                if let Some(turn) = self.turns.get(&session) {
                    match turn.words.send(word) {
                        Ok(()) => return,
                        // That turn has just ended.
                        Err(back) => word = back.0,
                    }
                }
                let (sender, queue) = mpsc::unbounded_channel();
                let _ = sender.send(word);
                let work = tokio::spawn(turn(self.out.clone(), session.clone(), queue));
                self.turns.insert(session, Turn { words: sender, work });
                return;
            }
            "session/cancel" => {
                if let Some(turn) = params["sessionId"].as_str().and_then(|session| self.turns.get(session)) {
                    let _ = turn.words.send(Word::Cancel);
                }
                return;
            }
            _ => Err((-32601, format!("{method} isn't supported"))),
        };
        if id.is_null() {
            return;
        }
        let _ = self.out.send(match reply {
            Ok(result) => json!({"jsonrpc": "2.0", "id": id, "result": result}),
            Err((code, text)) => json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": text}}),
        });
    }
}

fn words(prompt: &Value) -> String {
    let parts = prompt.as_array().into_iter().flatten().filter_map(|block| match block["type"].as_str()? {
        "text" => block["text"].as_str(),
        "resource" => block["resource"]["text"].as_str(),
        "resource_link" => block["uri"].as_str(),
        _ => None,
    });
    request(&parts.collect::<Vec<_>>().join("\n")).to_string()
}

/// T3 Code wraps a prompt in instructions for coding agents, which are longer than
/// a task may be and mean nothing on a phone. Only the person's words go on.
fn request(prompt: &str) -> &str {
    let wrapped = ["t3_code_instructions", "t3_code_orchestration_instructions"].iter().find_map(|tag| {
        let (_, rest) = prompt.strip_prefix(&format!("<{tag}>"))?.split_once(&format!("</{tag}>"))?;
        Some(rest.trim_start().strip_prefix("<user_request>")?.rsplit_once("</user_request>")?.0)
    });
    let words = wrapped.unwrap_or(prompt);
    words.rfind("<runtime_info>In case you're asked: you are running in T3 Code").map_or(words, |end| &words[..end]).trim()
}

/// How long a prompt waits for the owner to start a call.
const PATIENCE: Duration = Duration::from_secs(30 * 60);

/// Runs until no prompt is left. Each one is answered when the task ends.
async fn turn(out: mpsc::UnboundedSender<Value>, session: String, mut queue: mpsc::UnboundedReceiver<Word>) {
    let say = |text: &str| {
        let update = json!({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": format!("{text}\n\n")}});
        let _ = out.send(json!({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": session, "update": update}}));
    };
    let permit = |ask: &str, text: &str| {
        let options = json!([{"optionId": "yes", "name": "Allow", "kind": "allow_once"}, {"optionId": "no", "name": "Don't allow", "kind": "reject_once"}]);
        let call = json!({"toolCallId": ask, "title": text, "kind": "other", "status": "pending"});
        let _ = out.send(json!({"jsonrpc": "2.0", "id": format!("{session}/{ask}"), "method": "session/request_permission",
            "params": {"sessionId": session, "toolCall": call, "options": options}}));
    };
    loop {
        // Once closed, a late prompt begins a new turn instead of being lost.
        let first = match queue.try_recv() {
            Ok(first) => first,
            Err(_) => {
                queue.close();
                match queue.recv().await {
                    Some(first) => first,
                    None => return,
                }
            }
        };
        let Word::More(id, text) = first else { continue };
        let mut ids = vec![id];
        let reason = task(&text, &mut ids, &mut queue, &say, &permit).await.unwrap_or_else(|e| {
            say(&e.to_string());
            "end_turn"
        });
        for id in ids {
            let _ = out.send(json!({"jsonrpc": "2.0", "id": id, "result": {"stopReason": reason}}));
        }
    }
}

async fn task(
    text: &str,
    ids: &mut Vec<Value>,
    queue: &mut mpsc::UnboundedReceiver<Word>,
    say: &impl Fn(&str),
    permit: &impl Fn(&str, &str),
) -> io::Result<&'static str> {
    let mut line = Line::connect().await?;
    line.send(&json!({"type": "task", "text": text, "wait": true})).await?;
    let (mut cancelling, mut started, mut open) = (false, false, true);
    let patience = tokio::time::sleep(PATIENCE);
    tokio::pin!(patience);
    loop {
        let event = tokio::select! {
            event = line.next() => event?,
            word = queue.recv(), if open && !cancelling => {
                match word {
                    Some(Word::Cancel) => {
                        cancelling = true;
                        line.send(&json!({"type": "stop"})).await?;
                    }
                    Some(Word::More(id, text)) => {
                        ids.push(id);
                        line.send(&json!({"type": "more", "text": text})).await?;
                    }
                    Some(Word::Answer(ask, yes)) => line.send(&json!({"type": "answer", "ask": ask, "yes": yes})).await?,
                    None => open = false,
                }
                continue;
            }
            _ = &mut patience, if !started => {
                say("No call was started on the iPhone, so this task was dropped.");
                return Ok("end_turn");
            }
        };
        let Some(event) = event else { return Err(io::Error::other("dive-agent serve stopped")) };
        let text = event["text"].as_str().unwrap_or("");
        match event["type"].as_str() {
            Some("started") => started = true,
            Some("said") | Some("queued") => say(text),
            Some("note") => say(&format!("From the owner: {text}")),
            Some("added") if event["ok"] != true => say(text),
            Some("waiting") if event["ask"].is_string() => {
                say(&format!("Skydive asks: {text}"));
                permit(event["ask"].as_str().unwrap_or(""), text);
            }
            Some("waiting") => say(&format!("Waiting for the owner to answer on the iPhone: {text}")),
            Some("done") => {
                if !text.is_empty() && !cancelling {
                    say(text);
                }
                return Ok(if cancelling { "cancelled" } else { "end_turn" });
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn the_first_messages_follow_the_protocol() {
        let (out, mut queue) = mpsc::unbounded_channel();
        let mut agent = Agent { out, turns: HashMap::new(), sessions: 0 };
        agent.handle(json!({"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": 1}}));
        let answer = queue.recv().await.unwrap();
        assert!(answer["id"] == 0 && answer["result"]["protocolVersion"] == 1);
        agent.handle(json!({"jsonrpc": "2.0", "id": "a", "method": "session/new", "params": {"cwd": "/", "mcpServers": []}}));
        assert!(queue.recv().await.unwrap()["result"]["sessionId"].is_string());
        agent.handle(json!({"jsonrpc": "2.0", "id": 2, "method": "session/load", "params": {}}));
        assert_eq!(queue.recv().await.unwrap()["error"]["code"], -32601);
        // A notification gets no answer.
        agent.handle(json!({"jsonrpc": "2.0", "method": "unknown"}));
        assert!(queue.try_recv().is_err());
    }

    #[test]
    fn a_prompt_becomes_plain_words() {
        let blocks = json!([{"type": "text", "text": "a"}, {"type": "image", "data": ""}, {"type": "resource_link", "uri": "file:///b"},
            {"type": "resource", "resource": {"text": "c"}}]);
        assert_eq!(words(&blocks), "a\nfile:///b\nc");
        assert_eq!(words(&Value::Null), "");
    }

    #[test]
    fn instructions_for_coding_agents_stay_behind() {
        let about = "<runtime_info>In case you're asked: you are running in T3 Code through a harness.</runtime_info>";
        for tag in ["t3_code_instructions", "t3_code_orchestration_instructions"] {
            let prompt = format!("<{tag}>\n{}\n</{tag}>\n\n<user_request>\nOpen Settings\nand stop\n</user_request>\n\n{about}", "x".repeat(9000));
            assert_eq!(request(&prompt), "Open Settings\nand stop");
        }
        assert_eq!(request(&format!("Open Settings\n\n{about}")), "Open Settings");
        // Anything else is passed on whole.
        for plain in ["Type <user_request>a</user_request>", "<t3_code_instructions>unfinished"] {
            assert_eq!(request(plain), plain);
        }
    }
}
