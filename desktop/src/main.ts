/// <reference types="vite/client" />
import { createElement } from "react";
import * as dockIcons from "lucide-react";
import { createRoot } from "react-dom/client";
import { MagnifyingDock, type DockItem } from "./components/MagnifyingDock";
import {
  ArrowDownToLine,
  Check,
  FolderGit2,
  GitBranch,
  Link2,
  SquareTerminal,
  type IconNode,
} from "lucide";
import { basename, icon, node } from "./ui";
import { mountShelf } from "./shelf";
import { invoke } from "@tauri-apps/api/core";
import { open } from "@tauri-apps/plugin-dialog";

interface Catalog {
  projects: string[];
  spaces: string[];
}
interface Member {
  name: string;
  path: string;
  shared: boolean;
}
interface State {
  branch: string;
  branches: string[];
  dirty: boolean;
}
interface Session {
  agent: "claude" | "codex";
  id: string;
  title: string;
  modified: number;
}
interface History {
  sessions: Session[];
  memory: [string, string][];
}
interface Legacy {
  id: string;
  repository: string;
}
type Action = { type: string; [key: string]: unknown };
const api = <T>(action: Action) => invoke<T>("workbench", { action });
const field = <T extends HTMLElement>(id: string) =>
  document.getElementById(id) as T;
const content = field("content"),
  status = field("status");
const dialog = document.querySelector("dialog")!;
let catalog: Catalog = { projects: [], spaces: [] };
let route: "shelf" | "pool" | "space" = "shelf";
let spaceParent: "shelf" | "pool" = "shelf";
let selected = "",
  focusedSpace: string | undefined,
  busy = false;
let unmountShelf: (() => void) | undefined;
let renderedRoute: string | undefined;
const dock = createRoot(field("dock"));
const dialogDock = createRoot(field("dialog-dock"));
const backButton = { key: "back", label: "后退", Icon: dockIcons.ArrowLeft };
let selectedRepo = "";

function renderDock(items: DockItem[], active?: string) {
  dock.render(createElement(MagnifyingDock, {
    key: items.map(item => item.key).join("/"),
    items: [{ ...backButton, disabled: route === "shelf", run: goBack }, ...items], active,
    onSelect: (item: DockItem) => void run(item.run),
  }));
}

const actionIcons: Record<string, IconNode> = {
  登记本地仓库: FolderGit2,
  克隆远端仓库: ArrowDownToLine,
  打开终端: SquareTerminal,
};
async function run(task: () => Promise<void>) {
  if (busy) return;
  const previousRoute = renderedRoute;
  const trigger = document.activeElement;
  busy = true;
  field("shell").inert = true;
  status.textContent = "";
  try {
    await task();
  } catch (e) {
    status.textContent = String(e);
  } finally {
    busy = false;
    field("shell").inert = false;
    if (previousRoute !== renderedRoute) {
      content.querySelector("h1")?.focus({ preventScroll: true });
    } else if (
      trigger instanceof HTMLElement &&
      trigger.isConnected &&
      document.activeElement === document.body
    ) {
      trigger.focus({ preventScroll: true });
    }
  }
}
function button(label: string, task: () => Promise<void>) {
  const b = node("button", label);
  if (actionIcons[label]) b.prepend(icon(actionIcons[label]));
  b.onclick = () => void run(task);
  return b;
}
function heading(title: string) {
  const h = node("h1", title);
  h.tabIndex = -1;
  content.replaceChildren(h);

}
interface Prompt {
  label: string;
  options?: [string, string][];
  hint?: string;
  picker?: "folder" | "index";
}
async function ask(
  title: string,
  fields: Prompt[],
  submit: string,
  description?: HTMLElement,
): Promise<string[] | null> {
  dialog.querySelector("h2")!.textContent = title;
  const controls = fields.map((f, index) => {
    const group = node("div");
    group.className = "form-field";
    const label = node("label", f.label);
    const input = f.options ? node("select") : node("input");
    input.id = `editor-field-${index}`;
    label.htmlFor = input.id;
    const row = node("div");
    row.className = "field-row";
    row.append(input);
    group.append(label, row);
    if (input instanceof HTMLSelectElement) {
      for (const [value, text] of f.options ?? [])
        input.add(new Option(text, value));
    } else {
      input.placeholder = f.hint ?? "";
      input.autocomplete = "off";
      input.spellcheck = false;
    }
    input.required = true;
    if (f.picker) {
      const folder = f.picker === "folder";
      const browse = node("button", folder ? "选择文件夹…" : "选择文件…");
      browse.type = "button";
      const error = node("small");
      error.setAttribute("role", "alert");
      browse.onclick = async () => {
        browse.disabled = true;
        error.textContent = "";
        try {
          const path = await open({
            title: f.label,
            directory: folder,
            filters: folder
              ? undefined
              : [{ name: "Gojo 索引", extensions: ["json"] }],
          });
          if (path !== null) input.value = path;
        } catch (e) {
          error.textContent = `选择失败，可手动输入路径。${String(e)}`;
        } finally {
          browse.disabled = false;
        }
      };
      row.append(browse);
      group.append(error);
    }
    return { group, input };
  });
  field("fields").replaceChildren(...controls.map((c) => c.group));
  if (description) field("fields").prepend(description);
  field("submit").textContent = submit;
  field<HTMLFormElement>("editor").onsubmit = (e) => {
    e.preventDefault();
    dialog.close("ok");
  };
  field("cancel").onclick = () => dialog.close("cancel");
  dialogDock.render(createElement(MagnifyingDock, {
    items: [{ ...backButton, run: async () => dialog.close("cancel") }],
    onSelect: (item: DockItem) => void item.run(),
  }));
  dialog.returnValue = "cancel";
  const done = new Promise<void>((resolve) =>
    dialog.addEventListener("close", () => resolve(), { once: true }),
  );
  dialog.showModal();
  await done;
  return dialog.returnValue === "ok"
    ? controls.map((c) => c.input.value)
    : null;
}
async function refresh() {
  catalog = await api<Catalog>({ type: "catalog" });
  if (route === "space" && !catalog.spaces.includes(selected)) route = spaceParent;
  const key = route === "space" ? selected : route;
  const changed = key !== renderedRoute;
  renderedRoute = key;
  field("shell").dataset.route = route;
  if (changed) selectedRepo = "";
  if (route !== "space") renderDock(homeDock, route);
  unmountShelf?.();
  unmountShelf = undefined;
  if (route === "shelf") {
    unmountShelf = mountShelf(content, {
      spaces: catalog.spaces,
      focused: focusedSpace,
      onFocus: (path) => {
        focusedSpace = path;
      },
      members: (space) => api<Member[]>({ type: "members", space }),
      onOpen: (path) =>
        void run(async () => {
          if (!path) return createSpace();
          await openSpace(path);
        }),
    });
  } else if (route === "pool") await poolView();
  else await spaceView(selected);
  if (changed) content.scrollTop = 0;
  if (changed && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const scale = route === "shelf" ? 1.025 : 0.96;
    content.animate(
      [
        { opacity: 0, transform: "scale(" + scale + ")" },
        { opacity: 1, transform: "scale(1)" },
      ],
      { duration: 420, easing: "cubic-bezier(.2,.78,.18,1)" },
    );
  }
}

async function registerProject() {
  const a = await ask(
    "登记公共项目",
    [{ label: "Git 仓库目录", picker: "folder" }],
    "登记",
  );
  if (!a) return;
  await api({ type: "register_project", path: a[0] });
  route = "pool";
  await refresh();
}

async function poolView() {
  heading("公共空间");
  const actions = node("div");
  actions.className = "actions page-actions";
  actions.append(button("登记本地仓库", registerProject));
  actions.append(
    button("克隆远端仓库", async () => {
      const a = await ask(
        "克隆到公共项目",
        [
          { label: "HTTPS 仓库地址" },
          { label: "克隆到哪个目录", picker: "folder" },
          { label: "本地文件夹名" },
        ],
        "克隆",
      );
      if (a) {
        await api({
          type: "clone_project",
          url: a[0],
          parent: a[1],
          name: a[2],
        });
        await refresh();
      }
    }),
  );
  const projects = node("div");
  projects.className = "project-grid";
  if (!catalog.projects.length) {
    const empty = node("div");
    empty.className = "empty-message pool-empty";
    empty.append(icon(FolderGit2), node("strong", "暂无公共项目"), actions);
    projects.append(empty);
  } else {
    content.append(actions);
  }
  content.append(projects);
  for (const path of catalog.projects) {
    const card = node("article");
    card.append(
      icon(FolderGit2),
      node("h3", basename(path)),
      node("small", path),
    );
    projects.append(card);
  }
  const legacy = await invoke<Legacy[]>("workspaces");
  if (legacy.length) content.append(node("h2", "早期单仓库工作区"));
  for (const old of legacy) {
    const row = node("article");
    row.append(
      node("h3", basename(old.repository)),
      node("small", old.repository),
      button("打开终端", () => invoke("open_terminal", { id: old.id })),
      button("移除工作区", async () => {
        if (!(await ask("移除工作区并保留源仓库？", [], "移除"))) return;
        await invoke("remove_workspace", { id: old.id });
        await refresh();
      }),
    );
    content.append(row);
  }
}
async function attachProject(space: string) {
  if (!catalog.projects.length)
    throw new Error("请先在「公共项目」中登记 Git 仓库。");
  const a = await ask(
    "加入公共项目",
    [
      { label: "项目", options: catalog.projects.map((p) => [p, p]) },
      {
        label: "加入方式",
        options: [
          ["link", "目录链接 · 共用工作目录"],
          ["clone", "Git 克隆 · 独立工作目录"],
        ],
      },
    ],
    "加入",
  );
  if (!a) return;
  await api({
    type: "attach",
    space,
    project: a[0],
    shared: a[1] === "link",
  });
  await refresh();
}

async function forgetSpace(space: string) {
  if (!(await ask(`取消登记「${basename(space)}」并保留全部文件？`, [], "取消登记"))) return;
  await api({ type: "forget_space", path: space });
  selected = "";
  await goBack();
}

async function showHistory(space: string, name: string) {
  const op = (operation: Action) => ({ type: "member", space, name, operation });
  const history = await api<History>(op({ type: "history" }));
  const notes = node("div");
  for (const [file, text] of history.memory) {
    const detail = node("details");
    detail.append(node("summary", file), node("pre", text));
    notes.append(detail);
  }
  if (!history.sessions.length && !history.memory.length) {
    notes.textContent = "这个项目还没有本地会话或记忆。";
  }
  const sessions = history.sessions.map((session, i): [string, string] =>
    [String(i), session.agent + " · " + session.title]);
  const answer = await ask(name + " · 会话与记忆",
    sessions.length ? [{ label: "会话", options: sessions }] : [],
    sessions.length ? "继续会话" : "关闭", notes);
  if (answer && sessions.length) {
    const session = history.sessions[Number(answer[0])];
    await api(op({ type: "resume", agent: session.agent, id: session.id }));
  }
}

function memberTools(space: string, m: Member, git?: State): DockItem[] {
  const op = (operation: Action) => api<void>({ type: "member", space, name: m.name, operation });
  const tools: DockItem[] = [
    { key: "terminal", label: "打开终端", Icon: dockIcons.SquareTerminal, run: () => op({ type: "terminal" }) },
    { key: "history", label: "会话与记忆", Icon: dockIcons.History, run: () => showHistory(space, m.name) },
  ];
  if (git) {
    tools.push({ key: "sync", label: "同步", Icon: dockIcons.RefreshCw, run: async () => {
      await op({ type: "pull" });
      await refresh();
      status.textContent = m.name + " 已同步";
    } });
    const branches = git.branches.filter(ref => ref !== git.branch);
    if (branches.length) tools.push({
      key: "switch", label: "切换分支", Icon: dockIcons.GitBranch, run: async () => {
        const answer = await ask(m.name + " · 切换分支", [{
          label: "从 " + git.branch + " 切换到", options: branches.map(ref => [ref, ref]),
        }], "切换");
        if (answer) {
          await op({ type: "switch", branch: answer[0] });
          await refresh();
        }
      },
    });
  }
  if (m.shared) tools.push({ key: "unlink", label: "解除链接", Icon: dockIcons.Link2Off, run: async () => {
    if (await ask(`解除「${m.name}」的链接并保留源仓库？`, [], "解除链接")) {
      await api({ type: "unlink", space, name: m.name });
      await refresh();
    }
  } });
  return tools;
}

async function spaceView(space: string) {
  const add: DockItem = { key: "attach", label: "加入公共项目", Icon: dockIcons.FolderPlus, run: () => attachProject(space) };
  const forget: DockItem = { key: "forget", label: "取消登记空间", Icon: dockIcons.FolderMinus, run: () => forgetSpace(space) };
  const spaceDock = (memberItems: DockItem[] = []) => renderDock([add, ...memberItems, forget]);
  spaceDock();
  const header = node("header");
  header.className = "space-heading";
  const title = node("h1", basename(space));
  title.tabIndex = -1;
  const path = node("small", space);
  path.title = space;
  header.append(title, path);
  content.replaceChildren(header);
  const members = await api<Member[]>({ type: "members", space });
  const grid = node("div");
  grid.className = "member-grid";
  grid.setAttribute("role", "radiogroup");
  grid.setAttribute("aria-label", "选择操作的仓库");
  content.append(grid);
  if (!members.length) {
    const empty = node("p", "暂无成员仓库");
    empty.className = "empty-message";
    empty.prepend(icon(FolderGit2));
    grid.append(empty);
    return;
  }
  if (!members.some(m => m.name === selectedRepo)) selectedRepo = members[0].name;
  for (const m of members) {
    const card = node("label");
    card.className = "member-card";
    const pick = node("input");
    pick.type = "radio";
    pick.name = "space-member";
    pick.className = "sr-only";
    pick.checked = selectedRepo === m.name;
    pick.setAttribute("aria-label", m.name);
    const kind = node("span");
    kind.className = "member-kind";
    kind.title = m.shared ? "共享链接" : "独立仓库";
    kind.setAttribute("role", "img");
    kind.setAttribute("aria-label", kind.title);
    kind.append(icon(m.shared ? Link2 : FolderGit2));
    const body = node("span");
    const summary = node("small");
    summary.className = "git-summary";
    body.append(node("strong", m.name), summary);
    const mark = node("span");
    mark.className = "selection-mark";
    mark.append(icon(Check));
    card.append(pick, kind, body, mark);
    grid.append(card);
    let git: State | undefined;
    try {
      git = await api<State>({ type: "member", space, name: m.name, operation: { type: "status" } });
      const branch = node("span", git.branch);
      branch.prepend(icon(GitBranch));
      const state = node("span", git.dirty ? "有本地改动" : "工作树干净");
      state.className = git.dirty ? "git-state dirty" : "git-state";
      summary.append(branch, state);
    } catch (e) {
      summary.textContent = String(e);
    }
    const selectMember = () => {
      selectedRepo = m.name;
      spaceDock(memberTools(space, m, git));
    };
    pick.onchange = selectMember;
    if (pick.checked) selectMember();
  }
}

async function createSpace() {
  const a = await ask(
    "创建编码空间",
    [{ label: "在哪个目录下创建", picker: "folder" }, { label: "空间名称" }],
    "创建",
  );
  if (a) {
    const created = await api<string>({
      type: "create_space",
      parent: a[0],
      name: a[1],
    });
    focusedSpace = created;
    await openSpace(created);
  }
}
async function registerSpace() {
  const a = await ask(
    "登记已有编码空间",
    [{ label: "包含成员仓库的目录", picker: "folder" }],
    "登记",
  );
  if (a) {
    await api({ type: "register_space", path: a[0] });
    focusedSpace = a[0];
    route = "shelf";
    await refresh();
  }
}
async function importIndex() {
  const a = await ask(
    "导入 Swift 版空间与公共项目",
    [
      {
        label: "Gojo 索引文件（index.json）",
        picker: "index",
        hint: "…/Library/Application Support/Gojo/index.json",
      },
    ],
    "导入",
  );
  if (a) {
    const missing = await api<string[]>({ type: "import_swift", path: a[0] });
    await refresh();
    status.textContent = missing.length
      ? "已导入可用目录，以下路径不可用：" + missing.join("、")
      : "导入完成";
  }
}
async function openSpace(path: string) {
  spaceParent = route === "pool" ? "pool" : "shelf";
  selected = path;
  route = "space";
  await refresh();
}

async function goBack() {
  route = route === "space" ? spaceParent : "shelf";
  await refresh();
}

/* the dock's set; the icon bar (GlassIconBar.tsx) carries the same
   five: they are the same navigation in two different materials */
const homeDock: DockItem[] = [
  { key: "pool", label: "公共空间", Icon: dockIcons.Globe, run: async () => { route = "pool"; await refresh(); } },
  { key: "create", label: "新建空间", Icon: dockIcons.Plus, run: createSpace },
  { key: "register", label: "登记已有空间", Icon: dockIcons.FolderInput, run: registerSpace },
  { key: "import", label: "导入 Swift 索引", Icon: dockIcons.Download, run: importIndex },
];
renderDock(homeDock, "shelf");
void run(refresh);
