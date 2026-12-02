import {
  createElement,
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from "react";
import { flushSync } from "react-dom";
import { createRoot } from "react-dom/client";
import {
  ArrowUpRight,
  ChevronLeft,
  ChevronRight,
  FolderGit2,
  Link2,
  Plus,
  type IconNode,
} from "lucide";
import { CardSwap } from "./components/CardSwap";
import { basename } from "./ui";

type Member = { name: string; shared: boolean };
interface ShelfOptions {
  spaces: string[];
  focused: string | undefined;
  onFocus: (path: string) => void;
  onOpen: (path: string) => void;
  members: (path: string) => Promise<Member[]>;
}

function Icon({ shape }: { shape: IconNode }) {
  return (
    <svg
      className="icon"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {shape.map(([tag, attrs], i) => createElement(tag, { ...attrs, key: i }))}
    </svg>
  );
}

function MemberPreview({
  path,
  front,
  load,
}: {
  path: string;
  front: boolean;
  load: ShelfOptions["members"];
}) {
  const [members, setMembers] = useState<Member[]>();
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    if (!front || members) return;
    let active = true;
    setFailed(false);
    load(path).then(
      (result) => {
        if (active) setMembers(result);
      },
      () => {
        if (active) setFailed(true);
      },
    );
    return () => {
      active = false;
    };
  }, [front, members, path, load]);
  return (
    <div className="csw-members">
      {members?.slice(0, 3).map((m) => (
        <span key={m.name}>
          <Icon shape={m.shared ? Link2 : FolderGit2} />
          {m.name}
        </span>
      ))}
      {members && members.length > 3 && (
        <small>还有 {members.length - 3} 个仓库</small>
      )}
      {members?.length === 0 && "暂无成员仓库"}
      {!members && front && (failed ? "无法读取成员仓库" : "正在读取成员…")}
    </div>
  );
}

function Shelf({ spaces, focused, onFocus, onOpen, members }: ShelfOptions) {
  const [current, setCurrent] = useState(() =>
    Math.max(0, spaces.indexOf(focused ?? "")),
  );
  const stage = useRef<HTMLDivElement>(null);
  const focusOnMove = useRef(false);
  const total = spaces.length;
  const currentPath = spaces[current] ?? "";
  const step = useCallback(
    (delta: number, focus = false) => {
      if (total < 2) return;
      focusOnMove.current = focus;
      setCurrent((i) => (i + delta + total) % total);
    },
    [total],
  );
  const next = useCallback(() => step(1), [step]);
  useLayoutEffect(() => {
    onFocus(currentPath);
    if (focusOnMove.current) {
      stage.current
        ?.querySelector<HTMLButtonElement>("[data-front] button")
        ?.focus({ preventScroll: true });
      focusOnMove.current = false;
    }
  }, [currentPath, onFocus]);

  useEffect(() => {
    function keydown(e: KeyboardEvent) {
      if (
        e.defaultPrevented ||
        (e.target instanceof Element && !!e.target.closest("#dock")) ||
        e.altKey ||
        e.metaKey ||
        e.ctrlKey ||
        stage.current?.closest("[inert]") ||
        document.querySelector("dialog[open]")
      )
        return;
      if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
        e.preventDefault();
        step(e.key === "ArrowLeft" ? -1 : 1, true);
      } else if (
        e.key === "Enter" &&
        !(e.target as Element).closest("button, input, select, textarea")
      ) {
        e.preventDefault();
        onOpen(currentPath);
      }
    }
    document.addEventListener("keydown", keydown);
    return () => document.removeEventListener("keydown", keydown);
  }, [step, onOpen, currentPath]);

  useEffect(() => {
    const el = stage.current!;
    // A trackpad keeps sending momentum events after fingers lift. Step once per gesture.
    let distance = 0,
      stepped = false,
      lastWheel = -Infinity;
    function wheel(e: WheelEvent) {
      const dx = e.deltaX || (e.shiftKey ? e.deltaY : 0);
      if (
        total < 2 ||
        !dx ||
        e.ctrlKey ||
        (!e.shiftKey && Math.abs(dx) < Math.abs(e.deltaY))
      )
        return;
      e.preventDefault();
      if (e.timeStamp - lastWheel > 160) {
        distance = 0;
        stepped = false;
      }
      lastWheel = e.timeStamp;
      distance +=
        dx * (e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? el.clientWidth : 1);
      if (!stepped && Math.abs(distance) >= 35) {
        stepped = true;
        step(Math.sign(distance), el.contains(document.activeElement));
      }
    }
    el.addEventListener("wheel", wheel, { passive: false });
    return () => el.removeEventListener("wheel", wheel);
  }, [total, step]);

  return (
    <>
      <h1 className="sr-only" tabIndex={-1}>编码空间</h1>
      <div
        className="stage"
        data-tauri-drag-region
        role="group"
        aria-label="编码空间切换器"
        ref={stage}
      >
        <CardSwap
          ids={total ? spaces : [""]}
          current={current}
          onNext={next}
          renderCard={(path, front) => (
            <div className="csw-face">
              <strong className="csw-name" title={path}>
                {path ? basename(path) : "新建编码空间"}
              </strong>
              {path ? (
                <MemberPreview path={path} front={front} load={members} />
              ) : (
                <p className="csw-empty">将同一任务的仓库放在一起</p>
              )}
              <button
                className="csw-open"
                onClick={() => onOpen(path)}
                aria-label={
                  path ? "打开编码空间，" + basename(path) : "创建编码空间"
                }
              >
                {path ? "进入空间" : "创建空间"}
                <Icon shape={path ? ArrowUpRight : Plus} />
              </button>
            </div>
          )}
        />
      </div>
      {total > 1 && (
        <div className="carousel-controls" data-tauri-drag-region="deep">
          <button
            className="step"
            aria-label="上一个空间"
            onClick={() => step(-1)}
          >
            <Icon shape={ChevronLeft} />
          </button>
          <span
            className="csw-position"
            aria-live="polite"
            aria-atomic="true"
            aria-label={
              basename(currentPath) +
              "，第 " +
              (current + 1) +
              " 个，共 " +
              total +
              " 个空间"
            }
          >
            {current + 1} / {total}
          </span>
          <button className="step" aria-label="下一个空间" onClick={next}>
            <Icon shape={ChevronRight} />
          </button>
        </div>
      )}
    </>
  );
}

export function mountShelf(host: HTMLElement, options: ShelfOptions) {
  const root = createRoot(host);
  flushSync(() => root.render(<Shelf {...options} />));
  return () => root.unmount();
}
