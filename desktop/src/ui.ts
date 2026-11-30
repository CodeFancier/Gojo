import { createElement, type IconNode } from "lucide";

export function icon(shape: IconNode) {
  return createElement(shape, {
    class: "icon",
    width: "18",
    height: "18",
    "stroke-width": "1.7",
    "aria-hidden": "true",
    focusable: "false",
  });
}

export function node<K extends keyof HTMLElementTagNameMap>(tag: K, text = "") {
  const el = document.createElement(tag);
  el.textContent = text;
  return el;
}

export const basename = (path: string) =>
  path.split(/[\\/]/).filter(Boolean).pop() || path;
