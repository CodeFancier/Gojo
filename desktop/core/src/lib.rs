pub mod history;
pub mod library;
use serde::Serialize;
use std::{
    fs, io,
    path::{Path, PathBuf},
    process::Command,
};
use uuid::Uuid;

#[derive(Serialize)]
pub struct Workspace {
    pub id: String,
    pub repository: PathBuf,
}

fn invalid(message: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, message)
}

fn directory(path: &Path) -> io::Result<()> {
    if !fs::symlink_metadata(path)?.file_type().is_dir() {
        return Err(invalid("工作区目录已被替换"));
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if fs::symlink_metadata(path)?.file_attributes() & 0x400 != 0 {
            return Err(invalid("工作区目录包含重解析点"));
        }
    }
    Ok(())
}

fn workspace_dir(root: &Path, id: &str) -> io::Result<PathBuf> {
    let uuid = Uuid::parse_str(id).map_err(|_| invalid("无效的工作区 ID"))?;
    if uuid.to_string() != id {
        return Err(invalid("无效的工作区 ID"));
    }
    directory(root)?;
    let path = root.join(id);
    directory(&path)?;
    Ok(path)
}

#[cfg(windows)]
use junction::create as link_repository;
#[cfg(unix)]
use std::os::unix::fs::symlink as link_repository;

pub fn create(root: &Path, repository: &Path) -> io::Result<Workspace> {
    if !repository.is_absolute() {
        return Err(invalid("请输入 Git 仓库的绝对路径"));
    }
    let repository = fs::canonicalize(repository)?;
    if !repository.join(".git").exists() {
        return Err(invalid("请选择 Git 工作树的根目录"));
    }
    let check = Command::new("git")
        .arg("-C")
        .arg(&repository)
        .args(["rev-parse", "--is-inside-work-tree"])
        .output()?;
    if !check.status.success() || check.stdout.trim_ascii() != b"true" {
        return Err(invalid("无法验证 Git 工作树"));
    }
    fs::create_dir_all(root)?;
    directory(root)?;
    let id = Uuid::new_v4().to_string();
    let workspace = root.join(&id);
    fs::create_dir(&workspace)?;
    if let Err(error) = link_repository(&repository, workspace.join("repository")) {
        #[cfg(windows)]
        let _ = fs::remove_dir(workspace.join("repository"));
        let _ = fs::remove_dir(&workspace);
        return Err(error);
    }
    Ok(Workspace { id, repository })
}

pub fn list(root: &Path) -> io::Result<Vec<Workspace>> {
    match directory(root) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        other => other?,
    }
    let mut spaces = Vec::new();
    for entry in fs::read_dir(root)? {
        let id = entry?.file_name().to_string_lossy().into_owned();
        if Uuid::parse_str(&id).is_err() {
            continue;
        }
        let dir = workspace_dir(root, &id)?;
        let repository = fs::read_link(&dir.join("repository"))?;
        spaces.push(Workspace { id, repository });
    }
    spaces.sort_by(|a, b| (&a.repository, &a.id).cmp(&(&b.repository, &b.id)));
    Ok(spaces)
}

pub fn remove(root: &Path, id: &str) -> io::Result<()> {
    let dir = workspace_dir(root, id)?;
    for child in fs::read_dir(&dir)? {
        if child?.file_name() != "repository" {
            return Err(invalid("工作区内还有其他文件，请先移走这些文件"));
        }
    }
    let link = dir.join("repository");
    fs::read_link(&link)?;
    #[cfg(unix)]
    fs::remove_file(link)?;
    #[cfg(windows)]
    fs::remove_dir(link)?;
    fs::remove_dir(dir)
}

pub fn open_terminal(root: &Path, id: &str) -> io::Result<()> {
    let link = workspace_dir(root, id)?.join("repository");
    fs::read_link(&link)?;
    terminal_at(&fs::canonicalize(link)?)
}

pub fn terminal_at(cwd: &Path) -> io::Result<()> {
    #[cfg(target_os = "macos")]
    {
        let status = Command::new("/usr/bin/open")
            .args(["-a", "Terminal"])
            .arg(&cwd)
            .status()?;
        if !status.success() {
            return Err(io::Error::other("Terminal 启动失败"));
        }
        Ok(())
    }
    #[cfg(windows)]
    let mut cmd = {
        use std::os::windows::process::CommandExt;
        let mut c = Command::new("cmd.exe");
        c.arg("/D").creation_flags(0x10);
        c
    };
    #[cfg(target_os = "linux")]
    {
        for terminal in ["x-terminal-emulator", "gnome-terminal", "konsole", "xterm"] {
            let mut command = Command::new(terminal);
            if terminal == "gnome-terminal" {
                command.arg("--working-directory").arg(&cwd);
            }
            if terminal == "konsole" {
                command.arg("--workdir").arg(&cwd);
            }
            match command.current_dir(&cwd).spawn() {
                Ok(child) => {
                    reap(child);
                    return Ok(());
                }
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                Err(e) => return Err(e),
            }
        }
        Err(invalid("未找到支持的终端程序"))
    }
    #[cfg(windows)]
    {
        reap(cmd.current_dir(dunce::simplified(cwd)).spawn()?);
        Ok(())
    }
}

#[cfg(not(target_os = "macos"))]
fn reap(mut child: std::process::Child) {
    std::thread::spawn(move || {
        let _ = child.wait();
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_a_replaced_workspace_directory() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("spaces");
        let external = temp.path().join("external");
        let target = temp.path().join("target");
        for path in [&root, &external, &target] {
            fs::create_dir(path).unwrap();
        }
        let id = Uuid::new_v4().to_string();
        link_repository(&target, external.join("repository")).unwrap();
        link_repository(&external, root.join(&id)).unwrap();
        assert!(remove(&root, &id).is_err());
        assert!(fs::read_link(external.join("repository")).is_ok());
    }

    #[test]
    fn rejects_a_real_directory_in_place_of_the_member_link() {
        let temp = tempfile::tempdir().unwrap();
        let id = Uuid::new_v4().to_string();
        let member = temp.path().join(&id).join("repository");
        fs::create_dir_all(&member).unwrap();
        fs::write(member.join("work"), "untracked").unwrap();
        assert!(remove(temp.path(), &id).is_err());
        assert_eq!(fs::read(member.join("work")).unwrap(), b"untracked");
    }

    #[test]
    fn removing_workspace_preserves_staged_and_unstaged_content() {
        let temp = tempfile::tempdir().unwrap();
        let repo = temp.path().join("repo with spaces");
        assert!(Command::new("git")
            .arg("init")
            .arg(&repo)
            .status()
            .unwrap()
            .success());
        fs::write(repo.join("file"), "staged").unwrap();
        assert!(Command::new("git")
            .arg("-C")
            .arg(&repo)
            .args(["add", "file"])
            .status()
            .unwrap()
            .success());
        fs::write(repo.join("file"), "modified").unwrap();
        let root = temp.path().join("spaces");
        let space = create(&root, &repo).unwrap();
        assert_eq!(list(&root).unwrap()[0].id, space.id);
        let dir = root.join(&space.id);
        assert_eq!(fs::read(dir.join("repository/file")).unwrap(), b"modified");
        assert!(remove(&root, "../repo with spaces").is_err());
        fs::write(dir.join("notes"), "keep").unwrap();
        assert!(remove(&root, &space.id).is_err());
        fs::remove_file(dir.join("notes")).unwrap();
        remove(&root, &space.id).unwrap();
        assert!(list(&root).unwrap().is_empty());
        assert_eq!(fs::read(repo.join("file")).unwrap(), b"modified");
        assert_eq!(
            Command::new("git")
                .arg("-C")
                .arg(repo)
                .args(["show", ":file"])
                .output()
                .unwrap()
                .stdout,
            b"staged"
        );
    }
}
