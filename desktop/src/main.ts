/// <reference types="vite/client" />
import wordmark from "../../BrandAssets/exports/wordmark/gojo-wordmark.png?url";
import {
  ArrowDownToLine,
  ArrowLeft,
  ArrowUpRight,
  ChevronRight,
  FolderGit2,
  FolderInput,
  GitBranch,
  Globe,
  History as HistoryIcon,
  Link2,
  Link2Off,
  Plus,
  RefreshCw,
  SquareTerminal,
  Unplug,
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
let selected = "",
  focusedSpace: string | undefined,
  busy = false;
let renderedRoute: string | undefined;
field<HTMLImageElement>("wordmark").src = wordmark;

const actionIcons: Record<string, IconNode> = {
  登记本地仓库: FolderGit2,
  克隆远端仓库: ArrowDownToLine,
  加入公共项目: Plus,
  切换分支: GitBranch,
  同步: RefreshCw,
  解除链接: Link2Off,
  取消登记: Unplug,
  打开终端: SquareTerminal,
  会话与记忆: HistoryIcon,
  继续会话: ArrowUpRight,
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
function bind(id: string, task: () => Promise<void>) {
  field(id).onclick = () => void run(task);
}
function heading(title: string, sub: string) {
  const h = node("h1", title);
  h.tabIndex = -1;
  const p = node("p", sub);
  p.className = "path";
  content.replaceChildren(h, p);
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
  field("submit").textContent = submit;
  field<HTMLFormElement>("editor").onsubmit = (e) => {
    e.preventDefault();
    dialog.close("ok");
  };
  field("cancel").onclick = () => dialog.close("cancel");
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
  if (route === "space" && !catalog.spaces.includes(selected)) route = "shelf";
  const key = route === "space" ? selected : route;
  const changed = key !== renderedRoute;
  renderedRoute = key;
  field("shell").dataset.route = route;
  field("tray").hidden = route === "pool";
  field("breadcrumb").textContent =
    route === "shelf"
      ? "工作台"
      : route === "pool"
        ? "公共空间"
        : basename(selected);
  field("project-count").textContent = catalog.projects.length + " 个公共项目";
  if (route === "shelf") {
    mountShelf(content, {
      spaces: catalog.spaces,
      focused: focusedSpace,
      onFocus: (path) => {
        focusedSpace = path;
      },
      members: (space) => api<Member[]>({ type: "members", space }),
      onOpen: (path) =>
        void run(async () => {
          if (!path) return createSpace();
          selected = path;
          route = "space";
          await refresh();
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
  heading("公共空间", "登记常用的本地 Git 仓库，按任务加入编码空间。");
  const actions = node("div");
  actions.className = "actions page-actions";
  actions.append(button("登记本地仓库", registerProject));
  content.append(actions);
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
  content.append(projects);
  if (!catalog.projects.length) {
    const empty = node("p", "暂无公共项目");
    empty.className = "empty-message";
    empty.prepend(icon(FolderGit2));
    projects.append(empty);
  }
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
async function spaceView(space: string) {
  heading(basename(space), space);
  const actions = node("div");
  actions.className = "actions page-actions";
  content.append(actions);
  actions.append(
    button("加入公共项目", async () => {
      if (!catalog.projects.length)
        throw new Error("请先在「公共项目」中登记 Git 仓库。");
      const a = await ask(
        "加入公共项目",
        [
          { label: "项目", options: catalog.projects.map((p) => [p, p]) },
          {
            label: "加入方式",
            options: [
              ["link", "目录链接 · 共用源仓库"],
              ["clone", "Git 克隆 · 独立开发"],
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
    }),
    button("取消登记", async () => {
      if (!(await ask("取消登记并保留全部文件？", [], "取消登记"))) return;
      await api({ type: "forget_space", path: space });
      selected = "";
      route = "shelf";
      await refresh();
    }),
  );
  const members = await api<Member[]>({ type: "members", space });
  const grid = node("div");
  grid.className = "member-grid";
  content.append(grid);
  if (!members.length) {
    const empty = node("p", "当前空间还没有成员仓库。");
    empty.className = "empty-message";
    empty.prepend(icon(FolderGit2));
    grid.append(empty);
  }
  for (const m of members) {
    const card = node("article");
    const summary = node("small");
    const op = <T>(operation: Action) =>
      api<T>({ type: "member", space, name: m.name, operation });
    const controls = node("div");
    controls.className = "actions";
    const name = node("h3", m.name);
    name.prepend(icon(m.shared ? Link2 : FolderGit2));
    card.append(name, summary, controls);
    grid.append(card);
    try {
      const git = await op<State>({ type: "status" });
      const branch = node("code", git.branch);
      branch.prepend(icon(GitBranch));
      const state = node("span", git.dirty ? "有本地改动" : "工作树干净");
      state.className = git.dirty ? "git-state dirty" : "git-state";
      summary.className = "git-summary";
      summary.append(
        node("span", m.shared ? "共享链接" : "独立仓库"),
        branch,
        state,
      );
      controls.append(
        button("切换分支", async () => {
          if (!git.branches.length) throw new Error("当前仓库还没有本地分支。");
          const a = await ask(
            "切换本地分支",
            [{ label: "分支", options: git.branches.map((b) => [b, b]) }],
            "切换",
          );
          if (a) {
            await op({ type: "switch", branch: a[0] });
            await refresh();
          }
        }),
        button("同步", async () => {
          await op({ type: "pull" });
          await refresh();
          status.textContent = "已同步";
        }),
      );
    } catch (e) {
      summary.textContent = String(e);
    }
    if (m.shared)
      controls.append(
        button("解除链接", async () => {
          if (await ask("解除这个成员的链接并保留源仓库？", [], "解除链接")) {
            await api({ type: "unlink", space, name: m.name });
            await refresh();
          }
        }),
      );
    controls.append(
      button("打开终端", () => op({ type: "terminal" })),
      button("会话与记忆", async () => {
        const history = await op<History>({ type: "history" });
        const details = node("section");
        for (const s of history.sessions) {
          const row = node("p", s.agent + " · " + s.title + " ");
          row.append(
            button("继续会话", () =>
              op({ type: "resume", agent: s.agent, id: s.id }),
            ),
          );
          details.append(row);
        }
        for (const [file, text] of history.memory) {
          const doc = node("details");
          doc.append(node("summary", file), node("pre", text));
          details.append(doc);
        }
        if (!history.sessions.length && !history.memory.length)
          details.textContent = "这个项目还没有本地会话或记忆。";
        card.querySelector("section")?.remove();
        card.append(details);
      }),
    );
  }
}
bind("home", async () => {
  route = "shelf";
  await refresh();
});
bind("back", async () => {
  route = "shelf";
  await refresh();
});
bind("quick-register", registerProject);
bind("pool", async () => {
  route = "pool";
  await refresh();
});
async function createSpace() {
  const a = await ask(
    "创建编码空间",
    [{ label: "在哪个目录下创建", picker: "folder" }, { label: "空间名称" }],
    "创建",
  );
  if (a) {
    selected = await api<string>({
      type: "create_space",
      parent: a[0],
      name: a[1],
    });
    focusedSpace = selected;
    route = "space";
    await refresh();
  }
}
bind("register", async () => {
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
});
bind("import", async () => {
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
});
field("register").prepend(icon(FolderInput));
field("import").prepend(icon(ArrowDownToLine));
field("back").prepend(icon(ArrowLeft));
field("quick-register").prepend(icon(Plus));
field("pool").querySelector(".tray-icon")!.append(icon(Globe));
field("pool").querySelector(".tray-arrow")!.append(icon(ChevronRight));
document.addEventListener("keydown", (event) => {
  if (
    route !== "shelf" ||
    busy ||
    dialog.open ||
    event.altKey ||
    event.metaKey ||
    event.ctrlKey
  )
    return;
  if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
  const step = event.key === "ArrowLeft" ? "-1" : "1";
  const b = content.querySelector<HTMLButtonElement>(
    '[data-step="' + step + '"]',
  );
  if (!b || b.disabled) return;
  event.preventDefault();
  b.click();
  content
    .querySelector<HTMLButtonElement>('[data-slot="center"]')
    ?.focus({ preventScroll: true });
});
void run(refresh);
