use gojo_workspaces::{
    history,
    library::{self, Library},
};
use serde_json::json;
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};
use tempfile::tempdir;

fn git(repo: &Path, args: &[&str]) {
    let output = Command::new("git")
        .arg("-C")
        .arg(repo)
        .args(args)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
}

fn make_repo(root: &Path, name: &str) -> PathBuf {
    let repo = root.join(name);
    fs::create_dir(&repo).unwrap();
    git(&repo, &["init", "-b", "main"]);
    fs::write(repo.join("file"), "base").unwrap();
    git(&repo, &["add", "file"]);
    git(
        &repo,
        &[
            "-c",
            "user.name=Gojo Tests",
            "-c",
            "user.email=test@example.org",
            "commit",
            "-m",
            "initial",
        ],
    );
    repo.canonicalize().unwrap()
}

#[test]
fn two_repositories_can_share_a_space_without_sharing_clone_changes() {
    let tmp = tempdir().unwrap();
    let api = make_repo(tmp.path(), "backend");
    let ui = make_repo(tmp.path(), "frontend");
    let data = tmp.path().join("data");
    let mut db = Library::open(&data).unwrap();
    db.register_project(&api).unwrap();
    db.register_project(&ui).unwrap();
    db.create_space(tmp.path(), "Issue 42").unwrap();
    let space = tmp.path().join("Issue 42").canonicalize().unwrap();
    db.attach(&space, &ui, true).unwrap();
    db.attach(&space, &api, false).unwrap();
    assert!(db.attach(&space, &api, true).is_err());
    let members = db.members(&space).unwrap();
    assert_eq!(members.len(), 2);
    assert!(!members[0].shared && members[1].shared);
    let clone = db.member(&space, "backend").unwrap();
    git(&clone, &["branch", "feature"]);
    library::switch(&clone, "feature").unwrap();
    assert_eq!(library::status(&clone).unwrap().branch, "feature");
    assert_eq!(library::status(&api).unwrap().branch, "main");
    library::switch(&clone, "main").unwrap();
    fs::write(api.join("file"), "upstream").unwrap();
    git(
        &api,
        &[
            "-c",
            "user.name=Gojo Tests",
            "-c",
            "user.email=test@example.org",
            "commit",
            "-am",
            "upstream",
        ],
    );
    library::pull(&clone).unwrap();
    assert_eq!(fs::read(clone.join("file")).unwrap(), b"upstream");
    let link = db.member(&space, "frontend").unwrap();
    fs::write(link.join("file"), "local work").unwrap();
    assert!(library::status(&ui).unwrap().dirty);
    assert!(db.member(&space, "../frontend").is_err());
    drop(db);
    let mut db = Library::open(&data).unwrap();
    assert!(db.catalog.spaces.contains(&space));
    db.forget_space(&space).unwrap();
    assert!(db.members(&space).is_err());
    assert_eq!(fs::read(ui.join("file")).unwrap(), b"local work");
    assert!(clone.is_dir());
}

#[test]
fn imports_swift_index_and_nested_public_project_by_reference() {
    let tmp = tempdir().unwrap();
    let pool = tmp.path().join("pool");
    fs::create_dir_all(pool.join(".gojo")).unwrap();
    let team = pool.join("team");
    fs::create_dir(&team).unwrap();
    let repo = make_repo(&team, "service");
    let public =
        json!({"projects":[{"name":"service","relativePath":"team/service"},{"name":"missing"}]});
    fs::write(pool.join(".gojo/public.json"), public.to_string()).unwrap();
    let space = tmp.path().join("existing");
    fs::create_dir(&space).unwrap();
    let index = tmp.path().join("index.json");
    fs::write(
        &index,
        json!({"publicSpacePath":pool,"codingSpacePaths":[space]}).to_string(),
    )
    .unwrap();
    let mut db = Library::open(&tmp.path().join("data")).unwrap();
    assert_eq!(db.import_swift(&index).unwrap(), vec![pool.join("missing")]);
    assert!(db.catalog.projects.contains(&repo));
    assert!(db.catalog.spaces.contains(&space.canonicalize().unwrap()));
}

#[test]
fn history_matches_project_and_skips_other_codex_sessions() {
    let tmp = tempdir().unwrap();
    let repo = make_repo(tmp.path(), "project");
    let home = tmp.path().join("home");
    let raw = repo.to_string_lossy();
    let key: String = raw
        .trim_start_matches(r"\\?\")
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { '-' })
        .collect();
    let claude = home.join(".claude/projects").join(key);
    fs::create_dir_all(claude.join("memory")).unwrap();
    fs::write(claude.join("memory/MEMORY.md"), "design notes").unwrap();
    fs::write(
        claude.join("8dc94c0c-c5d4-41bc-939d-92adf78810c7.jsonl"),
        r#"{"type":"user","message":{"content":"adjust layout"}}"#,
    )
    .unwrap();
    let codex = home.join(".codex/sessions/2026/01/01");
    fs::create_dir_all(&codex).unwrap();
    for (name, path) in [("match", repo.as_path()), ("other", home.as_path())] {
        fs::write(codex.join(format!("{name}.jsonl")),format!("{}\n{}\n",
            json!({"type":"session_meta","payload":{"cwd":path,"id":"ae85b205-f333-4ee9-b5c4-f8aa3bc06324"}}),
            json!({"payload":{"role":"user","content":[{"text":"build service"}]}}))).unwrap();
    }
    let result = history::read(&home, &repo).unwrap();
    assert_eq!(
        result.memory,
        vec![("MEMORY.md".into(), "design notes".into())]
    );
    assert_eq!(result.sessions.len(), 2);
    assert!(result.sessions.iter().any(|s| s.title == "build service"));
    assert!(result.sessions.iter().any(|s| s.title == "adjust layout"));
}
