//! Lets another agent give Skydive a task on the iPhone and read its answers.
//!
//! `serve` waits for the phone, which connects by itself during a call. `acp`
//! speaks the Agent Client Protocol on stdin and stdout, for editors and agent
//! apps. `ask` does one task from a shell.
mod acp;
mod hub;
mod identity;

use serde_json::{json, Value};
use std::{process::ExitCode, time::Duration};

const USAGE: &str = "dive-agent serve [--port 27043] [--wake COMMAND]
                                  wait for the iPhone (keep this running). COMMAND
                                  opens Mobile Dive when a task needs a call
dive-agent pair [--address A,B] [--port 27043] [--print]
                                  copy the code for Settings > Agents in Mobile Dive
dive-agent acp                    Agent Client Protocol on stdin and stdout
dive-agent ask [--wait] \"TASK\"    one task, answers on stdout (--wait also waits for a call)
dive-agent tell \"TEXT\"            add to or correct the task that is running
dive-agent answer yes|no          decide what Skydive asks. \"ask\" ends with code 3
                                  to let you, and this goes on with the same task
dive-agent inbox [--wait]         what the owner asked Skydive to pass on
dive-agent hangup                 end the call
dive-agent status                 whether a call is running on the iPhone";

fn option(words: &mut Vec<String>, name: &str) -> Option<String> {
    let at = words.iter().position(|w| w == name)?;
    words.remove(at);
    (at < words.len()).then(|| words.remove(at))
}
fn flag(words: &mut Vec<String>, name: &str) -> bool {
    let at = words.iter().position(|w| w == name);
    at.map(|at| words.remove(at)).is_some()
}

#[tokio::main]
async fn main() -> ExitCode {
    let mut words: Vec<String> = std::env::args().skip(1).collect();
    let port = option(&mut words, "--port").map_or(Ok(27043), |p| p.parse::<u16>());
    let address = option(&mut words, "--address");
    let wake = option(&mut words, "--wake");
    let print = flag(&mut words, "--print");
    let wait = flag(&mut words, "--wait");
    let Ok(port) = port else { return usage() };
    let words: Vec<&str> = words.iter().map(String::as_str).collect();
    let result = match words.as_slice() {
        ["serve"] => hub::serve(port, wake).await,
        ["pair"] => identity::pair(address, port, print),
        ["acp"] => acp::run().await,
        ["ask", task] => return ask(task, wait).await,
        ["tell", text] => tell(json!({"type": "more", "text": text})).await,
        ["answer", word @ ("yes" | "no")] => return answer(*word == "yes").await,
        ["hangup"] => tell(json!({"type": "hangup"})).await,
        ["inbox"] => inbox(wait).await,
        ["status"] => status().await,
        _ => return usage(),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("dive-agent: {e}");
            ExitCode::FAILURE
        }
    }
}
fn usage() -> ExitCode {
    eprintln!("{USAGE}");
    ExitCode::from(2)
}

async fn status() -> std::io::Result<()> {
    let mut line = hub::Line::connect().await?;
    line.send(&json!({"type": "status"})).await?;
    let answer = line.next().await?.unwrap_or(Value::Null);
    println!("{}", if answer["phone"] == true { "A call is running on the iPhone." } else { "No call is running on the iPhone." });
    Ok(())
}

/// For a call or task that someone else started, such as one in an agent app.
async fn tell(message: Value) -> std::io::Result<()> {
    let mut line = hub::Line::connect().await?;
    line.send(&message).await?;
    match line.next().await? {
        Some(answer) if answer["ok"] == true => Ok(()),
        Some(answer) => Err(std::io::Error::other(answer["text"].as_str().unwrap_or("not added").to_string())),
        None => Err(std::io::Error::other("dive-agent serve stopped")),
    }
}

/// With `wait`, returns once there is something, so that a script can wait on it.
async fn inbox(wait: bool) -> std::io::Result<()> {
    let mut line = hub::Line::connect().await?;
    line.send(&json!({"type": "read", "wait": wait})).await?;
    while let Some(message) = line.next().await? {
        let notes: Vec<&str> = message["notes"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
        for note in &notes {
            println!("{note}");
        }
        if !wait || !notes.is_empty() {
            return Ok(());
        }
    }
    Err(std::io::Error::other("dive-agent serve stopped"))
}

async fn ask(task: &str, wait: bool) -> ExitCode {
    follow(json!({"type": "task", "text": task, "wait": wait})).await
}
/// Goes on with the task of a command that ended with a question.
async fn answer(yes: bool) -> ExitCode {
    follow(json!({"type": "answer", "yes": yes})).await
}

/// Skydive asks something that this agent may decide.
const QUESTION: u8 = 3;

/// Prints what happens until the task ends or needs a decision.
async fn follow(first: Value) -> ExitCode {
    let work = async {
        let mut line = hub::Line::connect().await?;
        line.send(&first).await?;
        loop {
            let event = tokio::select! {
                event = line.next() => event?,
                _ = tokio::signal::ctrl_c() => {
                    line.send(&json!({"type": "stop"})).await?;
                    let _ = tokio::time::timeout(Duration::from_secs(2), line.next()).await;
                    return Ok(ExitCode::from(130));
                }
            };
            let Some(event) = event else { return Err(std::io::Error::other("dive-agent serve stopped")) };
            let text = event["text"].as_str().unwrap_or("");
            match event["type"].as_str() {
                Some("said") => println!("{text}"),
                Some("queued") => eprintln!("{text}"),
                Some("note") => println!("From the owner: {text}"),
                Some("added") if event["ok"] != true => return Err(std::io::Error::other(text.to_string())),
                // Another program has the task and goes on with it.
                Some("added") if event["mine"] != true => return Ok(ExitCode::SUCCESS),
                Some("waiting") if event["ask"].is_string() => {
                    line.send(&json!({"type": "leave"})).await?;
                    println!("Skydive asks: {text}");
                    eprintln!("Decide within a minute with: dive-agent answer yes (or no). That also prints the rest.");
                    return Ok(ExitCode::from(QUESTION));
                }
                Some("waiting") => eprintln!("Waiting for the owner on the iPhone: {text}"),
                Some("done") => {
                    if !text.is_empty() {
                        eprintln!("{text}");
                    }
                    return Ok(if event["reason"] == "end" { ExitCode::SUCCESS } else { ExitCode::FAILURE });
                }
                _ => {}
            }
        }
    };
    work.await.unwrap_or_else(|e: std::io::Error| {
        eprintln!("dive-agent: {e}");
        ExitCode::FAILURE
    })
}
