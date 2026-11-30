use gojo_workspaces::{
    history::{self, Agent},
    library::{self, Library},
    terminal_at,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{io, path::PathBuf};
use tauri::{AppHandle, Manager};

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Action {
    Catalog,
    CloneProject {
        url: String,
        parent: PathBuf,
        name: String,
    },
    Unlink {
        space: PathBuf,
        name: String,
    },
    RegisterProject {
        path: PathBuf,
    },
    CreateSpace {
        parent: PathBuf,
        name: String,
    },
    RegisterSpace {
        path: PathBuf,
    },
    ForgetSpace {
        path: PathBuf,
    },
    ImportSwift {
        path: PathBuf,
    },
    Members {
        space: PathBuf,
    },
    Attach {
        space: PathBuf,
        project: PathBuf,
        shared: bool,
    },
    Member {
        space: PathBuf,
        name: String,
        operation: MemberAction,
    },
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum MemberAction {
    Status,
    Pull,
    Switch { branch: String },
    Terminal,
    History,
    Resume { agent: Agent, id: String },
}

fn perform(app: AppHandle, action: Action) -> io::Result<Value> {
    let data = app.path().app_local_data_dir().map_err(io::Error::other)?;
    let mut db = Library::open(&data)?;
    match action {
        Action::Catalog => return Ok(json!(db.catalog)),
        Action::Members { space } => return Ok(json!(db.members(&space)?)),
        Action::ImportSwift { path } => return Ok(json!(db.import_swift(&path)?)),
        Action::CloneProject { url, parent, name } => db.clone_project(&url, &parent, &name)?,
        Action::Unlink { space, name } => db.unlink_member(&space, &name)?,
        Action::RegisterProject { path } => db.register_project(&path)?,
        Action::RegisterSpace { path } => db.register_space(&path)?,
        Action::CreateSpace { parent, name } => return Ok(json!(db.create_space(&parent, &name)?)),
        Action::ForgetSpace { path } => db.forget_space(&path)?,
        Action::Attach {
            space,
            project,
            shared,
        } => db.attach(&space, &project, shared)?,
        Action::Member {
            space,
            name,
            operation,
        } => {
            let cwd = db.member(&space, &name)?;
            drop(db);
            match operation {
                MemberAction::Status => return Ok(json!(library::status(&cwd)?)),
                MemberAction::Pull => library::pull(&cwd)?,
                MemberAction::Switch { branch } => library::switch(&cwd, &branch)?,
                MemberAction::Terminal => terminal_at(&cwd)?,
                MemberAction::History => {
                    let home = app.path().home_dir().map_err(io::Error::other)?;
                    return Ok(json!(history::read(&home, &cwd)?));
                }
                MemberAction::Resume { agent, id } => history::resume(&cwd, agent, &id)?,
            }
        }
    }
    Ok(Value::Null)
}

#[tauri::command]
pub async fn workbench(app: AppHandle, action: Action) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || perform(app, action))
        .await
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())
}
