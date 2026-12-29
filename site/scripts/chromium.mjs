import { chromium } from "playwright-core";
import { existsSync, readdirSync } from "node:fs";
import { homedir } from "node:os";

/** A separate headless Chromium from the Playwright cache. It never touches the browser you use. */
export function launch() {
  if (process.env.CHROMIUM) return chromium.launch({ executablePath: process.env.CHROMIUM });
  for (const cache of [`${homedir()}/Library/Caches/ms-playwright`, `${homedir()}/.cache/ms-playwright`]) {
    if (!existsSync(cache)) continue;
    for (const version of readdirSync(cache).filter((name) => name.startsWith("chromium_headless_shell")).sort().reverse()) {
      for (const folder of readdirSync(`${cache}/${version}`).filter((name) => name.startsWith("chrome"))) {
        const file = readdirSync(`${cache}/${version}/${folder}`).find((name) => /^(chrome-)?headless[_-]shell$/.test(name));
        if (file) return chromium.launch({ executablePath: `${cache}/${version}/${folder}/${file}` });
      }
    }
  }
  throw new Error("No headless Chromium. Run: npx playwright-core install chromium-headless-shell");
}
