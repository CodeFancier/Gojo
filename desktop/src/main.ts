import { invoke } from "@tauri-apps/api/core";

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
  nav = field("spaces"),
  status = field("status");
const dialog = document.querySelector("dialog")!;
const basename = (path: string) =>
  path.split(/[\\/]/).filter(Boolean).pop() || path;
let catalog: Catalog = { projects: [], spaces: [] },
  selected = "",
  busy = false;
function node<K extends keyof HTMLElementTagNameMap>(tag: K, text = "") {
  const el = document.createElement(tag);
  el.textContent = text;
  return el;
}
async function run(task: () => Promise<void>) {
  if (busy) return;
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
  }
}
function button(label: string, task: () => Promise<void>) {
  const b = node("button", label);
  b.onclick = () => void run(task);
  return b;
}
function bind(id: string, task: () => Promise<void>) {
  field(id).onclick = () => void run(task);
}
function heading(title: string, sub: string) {
  const h = node("h1", title);
  const p = node("p", sub);
  p.className = "path";
  content.replaceChildren(h, p);
}
interface Prompt {
  label: string;
  options?: [string, string][];
  hint?: string;
}
async function ask(
  title: string,
  fields: Prompt[],
  submit: string,
): Promise<string[] | null> {
  dialog.querySelector("h2")!.textContent = title;
  const controls = fields.map((f) => {
    const label = node("label", f.label);
    const input = f.options ? node("select") : node("input");
    if (input instanceof HTMLSelectElement) {
      for (const [value, text] of f.options ?? [])
        input.add(new Option(text, value));
    } else {
      input.placeholder = f.hint ?? "";
      input.autocomplete = "off";
      input.spellcheck = false;
    }
    input.required = true;
    label.append(input);
    return { label, input };
  });
  field("fields").replaceChildren(...controls.map((c) => c.label));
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
  if (!catalog.spaces.includes(selected)) selected = "";
  nav.replaceChildren(
    ...catalog.spaces.map((path) => {
      const b = button(basename(path), async () => {
        selected = path;
        await refresh();
      });
      b.title = path;
      b.setAttribute("aria-current", String(path === selected));
      return b;
    }),
  );
  field("pool").setAttribute("aria-current", String(!selected));
  if (selected) await spaceView(selected);
  else await poolView();
}
async function poolView() {
  heading("公共项目", "登记常用的本地 Git 仓库，按任务加入编码空间。");
  content.append(
    button("登记本地仓库", async () => {
      const a = await ask(
        "登记公共项目",
        [{ label: "Git 仓库绝对路径" }],
        "登记",
      );
      if (!a) return;
      await api({ type: "register_project", path: a[0] });
      await refresh();
    }),
  );
  content.append(
    button("克隆远端仓库", async () => {
      const a = await ask(
        "克隆到公共项目",
        [
          { label: "HTTPS 仓库地址" },
          { label: "本地父目录绝对路径" },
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
  for (const path of catalog.projects) {
    const card = node("article");
    card.append(node("h3", basename(path)), node("small", path));
    content.append(card);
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
  actions.className = "actions";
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
      await refresh();
    }),
  );
  const members = await api<Member[]>({ type: "members", space });
  if (!members.length) content.append(node("p", "当前空间还没有成员仓库。"));
  for (const m of members) {
    const card = node("article");
    const summary = node("small");
    const op = <T>(operation: Action) =>
      api<T>({ type: "member", space, name: m.name, operation });
    const controls = node("div");
    controls.className = "actions";
    card.append(node("h3", m.name), summary, controls);
    content.append(card);
    try {
      const git = await op<State>({ type: "status" });
      summary.textContent = [
        m.shared ? "共享链接" : "独立仓库",
        git.branch,
        git.dirty ? "有本地改动" : "工作树干净",
      ].join(" · ");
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
bind("pool", async () => {
  selected = "";
  await refresh();
});
bind("create", async () => {
  const a = await ask(
    "创建编码空间",
    [{ label: "父目录绝对路径" }, { label: "空间名称" }],
    "创建",
  );
  if (a) {
    selected = await api<string>({
      type: "create_space",
      parent: a[0],
      name: a[1],
    });
    await refresh();
  }
});
bind("register", async () => {
  const a = await ask(
    "登记已有编码空间",
    [{ label: "包含成员仓库的目录绝对路径" }],
    "登记",
  );
  if (a) {
    await api({ type: "register_space", path: a[0] });
    await refresh();
  }
});
bind("import", async () => {
  const a = await ask(
    "导入 Swift 版空间与公共项目",
    [
      {
        label: "Gojo index.json 绝对路径",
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
void run(refresh);
