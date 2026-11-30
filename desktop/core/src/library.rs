//! The Rust desktop keeps its catalog in application data. Workspaces and repositories
//! stay in user-selected folders and can be opened independently of that catalog.
use crate::{directory, invalid, link_repository};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeSet,
    ffi::OsStr,
    fs, io,
    path::{Component, Path, PathBuf},
    process::{Command, Output},
};
use tempfile::{NamedTempFile, TempDir};

#[derive(Default, Serialize, Deserialize, Clone)]
pub struct Catalog {
    pub projects: BTreeSet<PathBuf>,
    pub spaces: BTreeSet<PathBuf>,
}

pub struct Library {
    data: PathBuf,
    pub catalog: Catalog,
    _lock: fs::File,
}

#[derive(Serialize)]
pub struct Member {
    pub name: String,
    pub path: PathBuf,
    pub shared: bool,
}

pub fn folder_name(name: &str) -> io::Result<&str> {
    let mut parts = Path::new(name).components();
    let base = name.split('.').next().unwrap_or("").to_ascii_uppercase();
    let reserved = matches!(base.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || ["COM", "LPT"].iter().any(|p| {
            base.strip_prefix(p)
                .is_some_and(|s| matches!(s, "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"))
        });
    if parts.next() != Some(Component::Normal(OsStr::new(name)))
        || parts.next().is_some()
        || name.starts_with('.')
        || name.ends_with([' ', '.'])
        || name.trim().is_empty()
        || reserved
        || name
            .chars()
            .any(|c| c.is_control() || r#"<>:"/\|?*"#.contains(c))
    {
        return Err(invalid("请输入有效的文件夹名称"));
    }
    Ok(name)
}

fn existing_dir(path: &Path) -> io::Result<PathBuf> {
    if !path.is_absolute() || !path.is_dir() {
        return Err(invalid("请选择现有目录的绝对路径"));
    }
    fs::canonicalize(path)
}

fn checked(output: Output) -> io::Result<String> {
    if !output.status.success() {
        return Err(io::Error::other(
            String::from_utf8_lossy(&output.stderr).trim().to_owned(),
        ));
    }
    Ok(String::from_utf8_lossy(&output.stdout)
        .trim_end()
        .to_owned())
}

fn git(repo: &Path, args: &[&str]) -> io::Result<String> {
    checked(
        Command::new("git")
            .current_dir(repo)
            .args(args)
            .env("GIT_TERMINAL_PROMPT", "0")
            .output()?,
    )
}

fn repository(path: &Path) -> io::Result<PathBuf> {
    let path = existing_dir(path)?;
    if !path.join(".git").exists() || git(&path, &["rev-parse", "--is-inside-work-tree"])? != "true"
    {
        return Err(invalid("请选择 Git 工作树的根目录"));
    }
    Ok(path)
}

impl Library {
    pub fn open(data: &Path) -> io::Result<Self> {
        fs::create_dir_all(data)?;
        let lock = fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(data.join("catalog.lock"))?;
        lock.lock()?;
        let catalog = match fs::File::open(data.join("catalog.json")) {
            Ok(f) => serde_json::from_reader(f)?,
            Err(e) if e.kind() == io::ErrorKind::NotFound => Catalog::default(),
            Err(e) => return Err(e),
        };
        Ok(Self {
            data: data.to_owned(),
            catalog,
            _lock: lock,
        })
    }

    fn save(&self) -> io::Result<()> {
        let mut tmp = NamedTempFile::new_in(&self.data)?;
        serde_json::to_writer_pretty(&mut tmp, &self.catalog)?;
        tmp.as_file().sync_all()?;
        tmp.persist(self.data.join("catalog.json"))?;
        Ok(())
    }

    pub fn register_project(&mut self, path: &Path) -> io::Result<()> {
        self.catalog.projects.insert(repository(path)?);
        self.save()
    }

    /// Import the Swift index by reference. Its manifests and repositories stay in place.
    pub fn import_swift(&mut self, index: &Path) -> io::Result<Vec<PathBuf>> {
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Index {
            public_space_path: Option<PathBuf>,
            coding_space_paths: Vec<PathBuf>,
        }
        #[derive(Deserialize)]
        struct Public {
            projects: Vec<Project>,
        }
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Project {
            name: String,
            relative_path: Option<PathBuf>,
        }
        let old: Index = serde_json::from_reader(fs::File::open(index)?)?;
        let mut unavailable = Vec::new();
        for space in old.coding_space_paths {
            match existing_dir(&space) {
                Ok(p) => {
                    self.catalog.spaces.insert(p);
                }
                Err(_) => unavailable.push(space),
            }
        }
        if let Some(pool) = old.public_space_path {
            if pool.is_dir() {
                let manifest = pool.join(".gojo/public.json");
                if manifest.try_exists()? {
                    let public: Public = serde_json::from_reader(fs::File::open(manifest)?)?;
                    for project in public.projects {
                        let rel = project
                            .relative_path
                            .unwrap_or_else(|| PathBuf::from(project.name));
                        if rel.components().all(|c| matches!(c, Component::Normal(_))) {
                            let path = pool.join(rel);
                            match repository(&path) {
                                Ok(p) => {
                                    self.catalog.projects.insert(p);
                                }
                                Err(_) => unavailable.push(path),
                            }
                        }
                    }
                }
            } else {
                unavailable.push(pool);
            }
        }
        self.save()?;
        Ok(unavailable)
    }

    pub fn register_space(&mut self, path: &Path) -> io::Result<()> {
        self.catalog.spaces.insert(existing_dir(path)?);
        self.save()
    }

    pub fn create_space(&mut self, parent: &Path, name: &str) -> io::Result<PathBuf> {
        let path = existing_dir(parent)?.join(folder_name(name)?);
        fs::create_dir(&path)?;
        if let Err(e) = self.register_space(&path) {
            let _ = fs::remove_dir(&path);
            return Err(e);
        }
        Ok(path)
    }

    pub fn forget_space(&mut self, path: &Path) -> io::Result<()> {
        if !self.catalog.spaces.remove(path) {
            return Err(invalid("工作区未登记"));
        }
        self.save()
    }

    fn space(&self, path: &Path) -> io::Result<()> {
        if !self.catalog.spaces.contains(path) {
            return Err(invalid("工作区未登记"));
        }
        directory(path)?;
        if fs::canonicalize(path)? != path {
            return Err(invalid("工作区路径已改变"));
        }
        Ok(())
    }

    pub fn members(&self, space: &Path) -> io::Result<Vec<Member>> {
        self.space(space)?;
        let mut members = Vec::new();
        for entry in fs::read_dir(space)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().into_owned();
            if folder_name(&name).is_err() || !entry.path().join(".git").exists() {
                continue;
            }
            members.push(Member {
                name,
                shared: fs::read_link(entry.path()).is_ok(),
                path: entry.path(),
            });
        }
        members.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(members)
    }

    pub fn member(&self, space: &Path, name: &str) -> io::Result<PathBuf> {
        self.space(space)?;
        let path = space.join(folder_name(name)?);
        repository(&path)?;
        Ok(path)
    }

    pub fn attach(&self, space: &Path, project: &Path, shared: bool) -> io::Result<()> {
        self.space(space)?;
        if !self.catalog.projects.contains(project) {
            return Err(invalid("项目未登记"));
        }
        let repo = repository(project)?;
        if space.starts_with(&repo) || repo.starts_with(space) {
            return Err(invalid("仓库与工作区目录不能相互包含"));
        }
        let name = repo
            .file_name()
            .and_then(OsStr::to_str)
            .ok_or_else(|| invalid("无法使用这个仓库名"))?;
        let dest = space.join(folder_name(name)?);
        if fs::symlink_metadata(&dest).is_ok() {
            return Err(invalid("工作区内已有同名成员"));
        }
        if shared {
            return link_repository(repo, dest);
        }
        clone_into(dunce::simplified(&repo).as_os_str(), &dest)
    }

    pub fn clone_project(&mut self, url: &str, parent: &Path, name: &str) -> io::Result<()> {
        if !url.starts_with("https://") {
            return Err(invalid("请输入 HTTPS 仓库地址"));
        }
        let dest = existing_dir(parent)?.join(folder_name(name)?);
        clone_into(OsStr::new(url), &dest)?;
        self.register_project(&dest)
    }

    pub fn unlink_member(&self, space: &Path, name: &str) -> io::Result<()> {
        self.space(space)?;
        let path = space.join(folder_name(name)?);
        fs::read_link(&path).map_err(|_| invalid("只能解除目录链接"))?;
        #[cfg(windows)]
        fs::remove_dir(path)?;
        #[cfg(unix)]
        fs::remove_file(path)?;
        Ok(())
    }
}

fn clone_into(source: &OsStr, dest: &Path) -> io::Result<()> {
    let parent = dest.parent().ok_or_else(|| invalid("无法确定仓库父目录"))?;
    if fs::symlink_metadata(dest).is_ok() {
        return Err(invalid("目标目录已存在"));
    }
    let temp = TempDir::new_in(parent)?;
    let clone = temp.path().join("clone");
    checked(
        Command::new("git")
            .args([
                "-c",
                "http.lowSpeedLimit=1000",
                "-c",
                "http.lowSpeedTime=60",
                "clone",
                "--no-local",
                "--",
            ])
            .arg(source)
            .arg(dunce::simplified(&clone))
            .env("GIT_TERMINAL_PROMPT", "0")
            .output()?,
    )?;
    if fs::symlink_metadata(dest).is_ok() {
        return Err(invalid("目标目录已存在"));
    }
    fs::rename(clone, dest)
}

#[derive(Serialize)]
pub struct GitStatus {
    pub branch: String,
    pub branches: Vec<String>,
    pub dirty: bool,
}

pub fn status(repo: &Path) -> io::Result<GitStatus> {
    let branch = git(repo, &["branch", "--show-current"])?;
    let branch = if branch.is_empty() {
        git(repo, &["rev-parse", "--short", "HEAD"])?
    } else {
        branch
    };
    Ok(GitStatus {
        branch,
        branches: git(
            repo,
            &["for-each-ref", "--format=%(refname:short)", "refs/heads"],
        )?
        .lines()
        .map(str::to_owned)
        .collect(),
        dirty: !git(repo, &["status", "--porcelain"])?.is_empty(),
    })
}

pub fn switch(repo: &Path, branch: &str) -> io::Result<()> {
    if branch.starts_with('-') || !status(repo)?.branches.iter().any(|b| b == branch) {
        return Err(invalid("请选择已有本地分支"));
    }
    git(repo, &["switch", "--", branch]).map(drop)
}

pub fn pull(repo: &Path) -> io::Result<()> {
    git(repo, &["pull", "--ff-only"]).map(drop)
}
