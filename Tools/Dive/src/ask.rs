//! What an agent does from a shell, through the `dive serve` that is running.
use crate::hub;
use serde_json::{json, Value};
use std::{process::ExitCode, time::Duration};

pub async fn status() -> std::io::Result<()> {
    let mut line = hub::Line::connect().await?;
    line.send(&json!({"type": "status"})).await?;
    let answer = line.next().await?.unwrap_or(Value::Null);
    println!("{}", if answer["phone"] == true { "A call is running on the iPhone." } else { "No call is running on the iPhone." });
    Ok(())
}

/// For a call or task that someone else started, such as one in an agent app.
pub async fn tell(message: Value) -> std::io::Result<()> {
    let mut line = hub::Line::connect().await?;
    line.send(&message).await?;
    match line.next().await? {
        Some(answer) if answer["ok"] == true => Ok(()),
        Some(answer) => Err(std::io::Error::other(answer["text"].as_str().unwrap_or("not added").to_string())),
        None => Err(std::io::Error::other("dive serve stopped")),
    }
}

/// With `wait`, returns once there is something, so that a script can wait on it.
pub async fn inbox(wait: bool) -> std::io::Result<()> {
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
    Err(std::io::Error::other("dive serve stopped"))
}

pub async fn ask(task: &str, wait: bool) -> ExitCode {
    follow(json!({"type": "task", "text": task, "wait": wait})).await
}
/// Goes on with the task of a command that ended with a question.
pub async fn answer(yes: bool) -> ExitCode {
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
            let Some(event) = event else { return Err(std::io::Error::other("dive serve stopped")) };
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
                    eprintln!("Decide within a minute with: dive answer yes (or no). That also prints the rest.");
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
        eprintln!("dive: {e}");
        ExitCode::FAILURE
    })
}
