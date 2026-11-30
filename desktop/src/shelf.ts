import {
  ArrowUpRight,
  ChevronLeft,
  ChevronRight,
  FolderGit2,
  Layers,
  Link2,
  Plus,
} from "lucide";
import { basename, icon, node } from "./ui";

interface ShelfOptions {
  spaces: string[];
  focused: string | undefined;
  onFocus: (path: string) => void;
  onOpen: (path: string) => void;
  members: (path: string) => Promise<{ name: string; shared: boolean }[]>;
}

function spaceMark() {
  const mark = node("span");
  mark.className = "space-mark";
  mark.setAttribute("aria-hidden", "true");
  mark.append(node("i"), node("i"), node("i"));
  return mark;
}

export function mountShelf(host: HTMLElement, options: ShelfOptions) {
  const paths = [...options.spaces, ""];
  let current = Math.max(0, paths.indexOf(options.focused ?? paths[0]));
  const heading = node("div");
  heading.className = "shelf-heading";
  const title = node("h1", "编码空间");
  title.tabIndex = -1;
  const count = node("span", String(options.spaces.length));
  count.className = "count";
  count.setAttribute("aria-label", options.spaces.length + " 个编码空间");
  heading.append(title, count);

  const stage = node("div");
  stage.className = "stage";
  stage.setAttribute("role", "group");
  stage.setAttribute("aria-label", "编码空间展示柜");
  const dots = node("div");
  dots.className = "pagination";
  const controls = node("div");
  controls.className = "carousel-controls";
  const prev = stepButton(-1),
    next = stepButton(1);
  controls.append(prev, dots, next);
  controls.hidden = paths.length < 2;

  function stepButton(delta: number) {
    const b = node("button");
    b.className = "step";
    b.dataset.step = String(delta);
    const name = delta < 0 ? "上一个空间" : "下一个空间";
    b.setAttribute("aria-label", name);
    b.title = name;
    b.append(icon(delta < 0 ? ChevronLeft : ChevronRight));
    b.onclick = () => move(current + delta);
    return b;
  }

  const previews = new Map<string, HTMLElement>();
  const cards = paths.map((path, index) => {
    const card = node("button");
    card.className = "shelf-card" + (path ? "" : " new-space");
    card.setAttribute(
      "aria-label",
      path ? "打开编码空间，" + basename(path) : "创建编码空间",
    );
    const face = node("span");
    face.className = "card-face";
    const name = node("strong", path ? basename(path) : "新建编码空间");
    name.className = "space-name";
    if (path) {
      const caption = node("span", "编码空间");
      caption.className = "card-caption";
      caption.prepend(icon(Layers));
      const preview = node("span");
      preview.className = "member-preview";
      previews.set(path, preview);
      const open = node("span", "进入空间");
      open.className = "enter-space";
      open.append(icon(ArrowUpRight));
      face.append(caption, name, preview, open);
      card.title = path;
    } else {
      const hint = node("span", "将同一任务的仓库放在一起");
      hint.className = "new-hint";
      const add = node("span");
      add.className = "add-symbol";
      add.append(icon(Plus));
      face.append(spaceMark(), name, hint, add);
    }
    card.append(face);
    card.onclick = () =>
      index === current ? options.onOpen(path) : move(index, true);
    stage.append(card);
    return card;
  });

  function loadPreview(path: string) {
    const preview = previews.get(path);
    if (!preview || preview.dataset.loaded) return;
    preview.dataset.loaded = "true";
    preview.textContent = "正在读取成员…";
    void options
      .members(path)
      .then((members) => {
        preview.replaceChildren();
        for (const member of members.slice(0, 3)) {
          const row = node("span", member.name);
          row.prepend(icon(member.shared ? Link2 : FolderGit2));
          preview.append(row);
        }
        if (members.length > 3)
          preview.append(
            node("small", "还有 " + (members.length - 3) + " 个仓库"),
          );
        if (!members.length) preview.textContent = "暂无成员仓库";
      })
      .catch(() => {
        preview.textContent = "无法读取成员仓库";
        delete preview.dataset.loaded;
      });
  }

  function move(index: number, takeFocus = false) {
    current = Math.min(paths.length - 1, Math.max(0, index));
    options.onFocus(paths[current]);
    cards.forEach((card, i) => {
      const offset = i - current;
      card.dataset.slot =
        offset === 0
          ? "center"
          : offset === -1
            ? "left"
            : offset === 1
              ? "right"
              : offset < 0
                ? "far-left"
                : "far-right";
      card.tabIndex = offset === 0 ? 0 : -1;
      card.setAttribute("aria-hidden", String(offset !== 0));
    });
    prev.disabled = current === 0;
    next.disabled = current === paths.length - 1;
    if (paths.length > 8) dots.textContent = current + 1 + " / " + paths.length;
    else
      Array.from(dots.children).forEach((dot, i) =>
        dot.classList.toggle("active", i === current),
      );
    dots.setAttribute(
      "aria-label",
      "第 " + (current + 1) + " 张，共 " + paths.length + " 张",
    );
    loadPreview(paths[current]);
    if (takeFocus) cards[current].focus({ preventScroll: true });
  }

  let startX: number | undefined;
  let swiped = false;
  stage.addEventListener("pointerdown", (e) => {
    startX = e.clientX;
    swiped = false;
  });
  stage.addEventListener("pointercancel", () => {
    startX = undefined;
  });
  stage.addEventListener("pointerup", (e) => {
    if (startX === undefined) return;
    const dx = e.clientX - startX;
    startX = undefined;
    if (Math.abs(dx) < 45 || paths.length < 2) return;
    swiped = true;
    move(current + (dx < 0 ? 1 : -1), true);
  });
  stage.addEventListener(
    "click",
    (e) => {
      if (swiped) {
        e.stopPropagation();
        swiped = false;
      }
    },
    true,
  );

  // A trackpad keeps sending momentum events after fingers lift. Step once per gesture.
  let wheelDistance = 0,
    wheelStepped = false,
    lastWheel = -Infinity;
  stage.addEventListener(
    "wheel",
    (e) => {
      const dx = e.deltaX || (e.shiftKey ? e.deltaY : 0);
      if (
        paths.length < 2 ||
        !dx ||
        e.ctrlKey ||
        (!e.shiftKey && Math.abs(dx) < Math.abs(e.deltaY))
      )
        return;
      e.preventDefault();
      if (e.timeStamp - lastWheel > 160) {
        wheelDistance = 0;
        wheelStepped = false;
      }
      lastWheel = e.timeStamp;
      wheelDistance +=
        dx *
        (e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? stage.clientWidth : 1);
      if (!wheelStepped && Math.abs(wheelDistance) >= 35) {
        wheelStepped = true;
        move(
          current + Math.sign(wheelDistance),
          stage.contains(document.activeElement),
        );
      }
    },
    { passive: false },
  );

  if (paths.length <= 8) dots.append(...paths.map(() => node("i")));
  host.replaceChildren(heading, stage, controls);
  move(current);
}
