#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod workbench;
use gojo_workspaces::{self as spaces, Workspace};
use std::path::PathBuf;
use tauri::{AppHandle, Manager};

fn root(app: &AppHandle) -> Result<PathBuf, String> {
    app.path()
        .app_local_data_dir()
        .map(|p| p.join("workspaces"))
        .map_err(|e| e.to_string())
}
#[tauri::command]
fn workspaces(app: AppHandle) -> Result<Vec<Workspace>, String> {
    spaces::list(&root(&app)?).map_err(|e| e.to_string())
}
#[tauri::command]
fn create_workspace(app: AppHandle, repository: PathBuf) -> Result<Workspace, String> {
    spaces::create(&root(&app)?, &repository).map_err(|e| e.to_string())
}
#[tauri::command]
fn remove_workspace(app: AppHandle, id: String) -> Result<(), String> {
    spaces::remove(&root(&app)?, &id).map_err(|e| e.to_string())
}
#[tauri::command]
fn open_terminal(app: AppHandle, id: String) -> Result<(), String> {
    spaces::open_terminal(&root(&app)?, &id).map_err(|e| e.to_string())
}
fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            workbench::workbench,
            workspaces,
            create_workspace,
            remove_workspace,
            open_terminal
        ])
        .run(tauri::generate_context!())
        .expect("无法启动 Gojo");
}
