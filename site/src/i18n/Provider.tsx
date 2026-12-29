import { createContext, useCallback, useContext, useMemo, useRef, useState, type ReactNode } from "react";
import { flushSync } from "react-dom";
import { config } from "../config";
import { dicts, paths, type Key, type Lang } from ".";

interface Value { lang: Lang; t(key: Key): string; extra: Record<keyof typeof dicts.en.extra, string>; speak(lang: Lang, from: Element): void }
const Context = createContext<Value | null>(null);
export const useText = () => useContext(Context)!;

const OUT = 110, IN = 240;

export function LanguageProvider({ start, children }: { start: Lang; children: ReactNode }) {
  const [lang, setLang] = useState(start), current = useRef(start), turn = useRef(0);

  /** The words fade, change and come back. The link that was pressed stays under the pointer, however long the texts above it are. */
  const speak = useCallback(async (next: Lang, from: Element) => {
    if (next === current.current) return;
    current.current = next;
    const mine = ++turn.current;
    try { localStorage.setItem("mewshelf.lang", next); } catch { /* private window */ }

    const words = matchMedia("(prefers-reduced-motion: reduce)").matches ? [] : visibleWords();
    const out = words.map((node) => node.animate([{ opacity: 0 }], { duration: OUT, easing: "ease-in", fill: "forwards" }));
    if (out.length) await new Promise((done) => setTimeout(done, OUT));
    if (mine === turn.current) {
      // A link in the fixed header does not move with the page: then the section on the screen is kept in place.
      const anchor = from.closest("header") ? sectionInView() : from, before = anchor?.getBoundingClientRect().top ?? 0;
      flushSync(() => setLang(next));
      head(next);
      if (anchor) scrollBy({ top: anchor.getBoundingClientRect().top - before, behavior: "instant" });
    }
    out.forEach((move) => move.cancel());
    words.forEach((node) => { if (node.isConnected) node.animate({ opacity: [0, 1] }, { duration: IN, easing: "ease-out" }); });
  }, []);

  const value = useMemo(() => ({ lang, ...dicts[lang], speak }), [lang, speak]);
  return <Context value={value}>{children}</Context>;
}

const isSeen = (box: DOMRect) => box.bottom > 0 && box.top < innerHeight && box.width > 0;
const visibleWords = () => [...document.querySelectorAll<HTMLElement>("#root :is([class^=t-], [class*=' t-'])")].filter((node) => isSeen(node.getBoundingClientRect()));
const sectionInView = () => [...document.querySelectorAll("main > *")].find((node) => node.getBoundingClientRect().bottom > innerHeight / 3);

function head(lang: Lang) {
  const { extra } = dicts[lang], url = config.site + paths[lang];
  document.documentElement.lang = lang;
  document.title = extra.title;
  const set = (selector: string, name: string, value: string) => document.querySelector(selector)?.setAttribute(name, value);
  set('meta[name="description"]', "content", extra.description);
  set('meta[property="og:title"]', "content", extra.title);
  set('meta[property="og:description"]', "content", extra.description);
  set('meta[property="og:url"]', "content", url);
  set('meta[property="og:locale"]', "content", lang === "ru" ? "ru_RU" : "en_US");
  set('link[rel="canonical"]', "href", url);
  history.replaceState(history.state, "", paths[lang] + location.search + location.hash);
}
