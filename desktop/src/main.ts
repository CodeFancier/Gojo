import { invoke } from "@tauri-apps/api/core";

interface Workspace { id: string; repository: string }
const form = document.querySelector("form")!;
const input = document.querySelector("input")!;
const status = document.querySelector<HTMLElement>("#status")!;
const spaces = document.querySelector<HTMLElement>("#spaces")!;
const dialog = document.querySelector("dialog")!;
let busy = false;

async function run(action: () => Promise<void>) {
  if (busy) return;
  busy = true;
  form.inert = spaces.inert = true;
  status.textContent = "";
  try { await action(); }
  catch (error) { status.textContent = String(error); }
  finally { busy = form.inert = spaces.inert = false; }
}

function button(label: string, action: () => Promise<void>) {
  const element = document.createElement("button");
  element.textContent = label;
  element.onclick = () => void run(action);
  return element;
}

async function refresh() {
  const items = await invoke<Workspace[]>("workspaces");
  spaces.replaceChildren();
  if (!items.length) spaces.textContent = "还没有工作区。";
  for (const {id, repository} of items) {
    const row = document.createElement("article");
    const info = document.createElement("div");
    const name = document.createElement("strong");
    name.textContent = repository.split(/[\\/]/).filter(Boolean).pop() || repository;
    const path = document.createElement("small");
    path.textContent = repository;
    info.append(name, path);
    row.append(info, button("打开终端", () => invoke("open_terminal", {id})),
      button("移除", async () => {
        document.querySelector("#confirm-path")!.textContent = repository;
        dialog.returnValue = "cancel";
        const closed = new Promise<void>(resolve => dialog.addEventListener("close", () => resolve(), {once:true}));
        dialog.showModal();
        await closed;
        if (dialog.returnValue !== "remove") return;
        await invoke("remove_workspace", {id});
        await refresh();
        status.textContent = "工作区已移除。";
      }));
    spaces.append(row);
  }
}

form.onsubmit = event => {
  event.preventDefault();
  void run(async () => {
    await invoke("create_workspace", {repository: input.value});
    input.value = "";
    await refresh();
    status.textContent = "工作区已创建。";
  });
};
void run(refresh);
