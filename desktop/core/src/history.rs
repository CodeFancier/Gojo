use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    fs,
    io::{self, BufRead, BufReader, Read},
    path::{Path, PathBuf},
    process::Command,
    time::UNIX_EPOCH,
};
use uuid::Uuid;

#[derive(Clone, Copy, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Agent {
    Claude,
    Codex,
}

#[derive(Serialize)]
pub struct Session {
    pub agent: Agent,
    pub id: String,
    pub title: String,
    pub modified: u64,
}
#[derive(Default, Serialize)]
pub struct History {
    pub sessions: Vec<Session>,
    pub memory: Vec<(String, String)>,
}

fn files(dir: &Path) -> io::Result<Vec<fs::DirEntry>> {
    match fs::read_dir(dir) {
        Ok(entries) => entries.collect(),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(e),
    }
}

fn title(value: &Value) -> Option<String> {
    let text = value
        .as_str()
        .or_else(|| value.as_array()?.iter().find_map(|p| p["text"].as_str()))?
        .trim();
    if text.is_empty() || text.starts_with('<') || text.starts_with("# AGENTS.md") {
        return None;
    }
    Some(
        text.split_whitespace()
            .collect::<Vec<_>>()
            .join(" ")
            .chars()
            .take(80)
            .collect(),
    )
}

fn session(path: &Path, agent: Agent, paths: &[PathBuf]) -> io::Result<Option<Session>> {
    let mut id = None;
    let mut label = None;
    let file = fs::File::open(path)?;
    let modified = file
        .metadata()?
        .modified()?
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    if agent == Agent::Claude {
        id = path
            .file_stem()
            .and_then(|s| s.to_str())
            .and_then(|s| Uuid::parse_str(s).ok());
    }
    for line in BufReader::new(file.take(512_000)).lines() {
        let Ok(obj) = serde_json::from_str::<Value>(&line?) else {
            continue;
        };
        let payload = &obj["payload"];
        match agent {
            Agent::Codex if obj["type"] == "session_meta" => {
                let Some(cwd) = payload["cwd"].as_str() else {
                    return Ok(None);
                };
                let cwd = Path::new(cwd);
                if !paths.iter().any(|p| p == cwd)
                    && !fs::canonicalize(cwd).is_ok_and(|p| paths.contains(&p))
                {
                    return Ok(None);
                }
                id = payload["id"].as_str().and_then(|s| Uuid::parse_str(s).ok());
            }
            Agent::Codex if id.is_some() && payload["role"] == "user" => {
                label = title(&payload["content"]);
                if label.is_some() {
                    break;
                }
            }
            Agent::Claude if obj["type"] == "ai-title" => {
                if let Some(t) = title(&obj["aiTitle"]) {
                    label = Some(t);
                    break;
                }
            }
            Agent::Claude if obj["type"] == "user" && obj["isMeta"] != true && label.is_none() => {
                label = title(&obj["message"]["content"]);
            }
            _ => {}
        }
    }
    Ok(id.map(|id| Session {
        id: id.to_string(),
        title: label.unwrap_or_else(|| id.to_string()),
        agent,
        modified,
    }))
}

pub fn read(home: &Path, project: &Path) -> io::Result<History> {
    let paths = [project.to_owned(), fs::canonicalize(project)?];
    let mut result = History::default();
    let mut seen = std::collections::BTreeSet::new();
    for p in &paths {
        // Win32 canonicalization may add the verbatim prefix to a drive path.
        let raw = p.to_string_lossy();
        let key: String = raw
            .trim_start_matches(r"\\?\")
            .chars()
            .map(|c| if c.is_alphanumeric() { c } else { '-' })
            .collect();
        let dir = home.join(".claude/projects").join(key);
        if !seen.insert(dir.clone()) {
            continue;
        }
        for entry in files(&dir)? {
            let path = entry.path();
            if entry.file_type()?.is_file() && path.extension().is_some_and(|e| e == "jsonl") {
                if let Some(item) = session(&path, Agent::Claude, &paths)? {
                    result.sessions.push(item);
                }
            }
        }
        for entry in files(&dir.join("memory"))? {
            if entry.file_type()?.is_file() && entry.path().extension().is_some_and(|e| e == "md") {
                let mut content = Vec::new();
                fs::File::open(entry.path())?
                    .take(512_000)
                    .read_to_end(&mut content)?;
                result.memory.push((
                    entry.file_name().to_string_lossy().into_owned(),
                    String::from_utf8_lossy(&content).into_owned(),
                ));
            }
        }
    }
    let mut dirs = vec![home.join(".codex/sessions")];
    while let Some(dir) = dirs.pop() {
        for entry in files(&dir)? {
            let kind = entry.file_type()?;
            if kind.is_dir() {
                dirs.push(entry.path());
            } else if kind.is_file() && entry.path().extension().is_some_and(|e| e == "jsonl") {
                if let Some(item) = session(&entry.path(), Agent::Codex, &paths)? {
                    result.sessions.push(item);
                }
            }
        }
    }
    result
        .sessions
        .sort_by_key(|s| std::cmp::Reverse(s.modified));
    result
        .memory
        .sort_by_key(|(name, _)| (name != "MEMORY.md", name.clone()));
    Ok(result)
}

pub fn resume(cwd: &Path, agent: Agent, session: &str) -> io::Result<()> {
    let id = Uuid::parse_str(session)
        .map_err(|_| super::invalid("无效的会话 ID"))?
        .to_string();
    let (tool, flag) = match agent {
        Agent::Claude => ("claude", "--resume"),
        Agent::Codex => ("codex", "resume"),
    };
    #[cfg(target_os = "macos")]
    {
        // Supply the directory and all command arguments as AppleScript argv.
        let script = r#"on run a
tell application "Terminal"
activate
do script "cd " & quoted form of (item 1 of a) & " && " & quoted form of (item 2 of a) & " " & quoted form of (item 3 of a) & " " & quoted form of (item 4 of a)
end tell
end run"#;
        let output = Command::new("/usr/bin/osascript")
            .args(["-e", script, "--"])
            .arg(cwd)
            .args([tool, flag, &id])
            .output()?;
        if !output.status.success() {
            return Err(io::Error::other(
                String::from_utf8_lossy(&output.stderr).into_owned(),
            ));
        }
        Ok(())
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // Only constants and a canonical UUID reach cmd.exe; cwd is a separate OS parameter.
        super::reap(
            Command::new("cmd.exe")
                .args(["/D", "/K", tool, flag, &id])
                .current_dir(dunce::simplified(cwd))
                .creation_flags(0x10)
                .spawn()?,
        );
        Ok(())
    }
    #[cfg(target_os = "linux")]
    {
        for (terminal, separator) in [
            ("gnome-terminal", "--"),
            ("konsole", "-e"),
            ("x-terminal-emulator", "-e"),
            ("xterm", "-e"),
        ] {
            match Command::new(terminal)
                .args([separator, tool, flag, &id])
                .current_dir(cwd)
                .spawn()
            {
                Ok(child) => {
                    super::reap(child);
                    return Ok(());
                }
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                Err(e) => return Err(e),
            }
        }
        Err(super::invalid("未找到支持的终端"))
    }
}
