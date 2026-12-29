// Checks the built page: npm run build && npm run check. Everything runs at once in a separate headless browser.
import { existsSync, readFileSync } from "node:fs";
import { launch } from "./chromium.mjs";
import { serve } from "./serve.mjs";

const { base, close } = await serve(), browser = await launch(), problems = [], report = [];
const wrong = (text) => problems.push(text), wait = (ms) => new Promise((done) => setTimeout(done, ms));
const phone = { hasTouch: true, isMobile: true };

async function open(path, { width = 1440, height = 900, storage, ...rest } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, locale: "en-US", ...rest }), page = await context.newPage(), name = `${path} ${width}`;
  page.documents = [];
  page.on("request", (r) => { if (r.isNavigationRequest()) page.documents.push(r.url()); if (!r.url().startsWith(base) && !r.url().startsWith("data:")) wrong(`${name}: a request to ${r.url()}`); });
  page.on("console", (m) => { if (["error", "warning"].includes(m.type())) wrong(`${name}: console ${m.type()}: ${m.text().slice(0, 300)}`); });
  page.on("pageerror", (e) => wrong(`${name}: ${e.message}`));
  page.on("response", (r) => { if (r.status() >= 400) wrong(`${name}: ${r.status()} ${r.url()}`); });
  if (storage) await context.addInitScript((values) => { for (const key in values) localStorage.setItem(key, values[key]); }, storage);
  await page.goto(base + path, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  await wait(200);
  return page;
}

/** The language changes in place: the same window, no navigation, the pressed link stays under the pointer. */
async function language(options, name) {
  const page = await open("/", options), changes = 6;
  await page.evaluate(() => { window.__marker = "the same window"; });
  const before = page.documents.length, read = () => page.evaluate(() => ({ top: document.querySelector("footer a[hreflang]").getBoundingClientRect().top, lang: document.documentElement.lang, path: location.pathname, marker: window.__marker, title: document.title, words: document.querySelector("main").innerText, canonical: document.querySelector("link[rel=canonical]").href, bottom: scrollY + innerHeight - document.documentElement.scrollHeight }));
  let worst = 0;
  for (let i = 0; i < changes; i++) {
    await page.evaluate(() => scrollTo({ top: document.documentElement.scrollHeight - innerHeight - 32, behavior: "instant" }));
    const was = await read(), next = was.lang === "en" ? "ru" : "en", where = `${name}: ${was.lang}→${next}`;
    const link = await page.locator("footer a[hreflang]").boundingBox(); await page.mouse.click(link.x + 4, link.y + link.height / 2);
    await wait(500);
    const now = await read(), moved = Math.abs(now.top - was.top);
    if (now.marker !== "the same window") wrong(`${where}: the window was replaced`);
    if (now.lang !== next || now.path !== (next === "ru" ? "/ru/" : "/") || now.words === was.words || now.title === was.title || !now.canonical.endsWith(now.path)) wrong(`${where}: the texts or the address did not change`);
    if (moved > 1 && now.bottom < -1) wrong(`${where}: the link moved by ${moved.toFixed(1)} px`);
    worst = Math.max(worst, moved);
  }
  // From the header in the middle of the page: the section on the screen stays where it is.
  await page.evaluate(() => scrollTo({ top: document.getElementById("privacy").offsetTop - 100, behavior: "instant" }));
  const top = () => page.evaluate(() => document.getElementById("privacy").getBoundingClientRect().top), was = await top();
  // By coordinates: a click by name scrolls the page first.
  const link = await page.locator("header a[hreflang]").boundingBox(); await page.mouse.click(link.x + 4, link.y + link.height / 2); await wait(500);
  if (Math.abs((await top()) - was) > 1) wrong(`${name}: the section moved by ${((await top()) - was).toFixed(1)} px`);
  if (page.documents.length !== before) wrong(`${name}: ${page.documents.length - before} navigation requests while changing the language`);
  report.push(`language, ${name}: ${changes + 1} changes, ${page.documents.length - before} navigations, the link moved by ${worst.toFixed(1)} px at most`);
  await page.context().close();
}

/** Words that stick out of the screen, of their button or of their card. What the drawings of the app cut on purpose does not count. */
async function fits(path, width, height) {
  const page = await open(path, { width, height, reducedMotion: "reduce", ...(width < 1100 ? phone : {}) });
  const bad = await page.evaluate(() => {
    const found = [], wide = document.documentElement.clientWidth, walker = document.createTreeWalker(document.getElementById("root"), NodeFilter.SHOW_TEXT), range = document.createRange();
    if (document.documentElement.scrollWidth > wide) found.push(`the page is ${document.documentElement.scrollWidth} wide`);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const parent = node.parentElement, text = node.nodeValue.trim();
      if (!text || !parent.getClientRects().length || parent.closest(".window, .forgotten-row")) continue;
      const cell = (parent.closest(".button, .small-button, .chip, .panel, .popup, .card, .column") ?? document.documentElement).getBoundingClientRect();
      range.selectNodeContents(node);
      for (const r of range.getClientRects()) if (r.width && (r.right > Math.min(wide - 8, cell.right + .5) || r.left < Math.max(8, cell.left - .5))) { found.push(`sticks out: ${text.slice(0, 40)}`); break; }
    }
    return [...new Set(found)];
  });
  for (const text of bad) wrong(`${path} ${width}: ${text}`);
  await page.context().close();
}

/** One main heading, names for everything that can be pressed, links that lead somewhere, loaded pictures, no cookies. */
async function manners(path) {
  const page = await open(path), total = await page.evaluate(() => document.documentElement.scrollHeight);
  for (let y = 0; y < total; y += 700) { await page.evaluate((top) => scrollTo({ top, behavior: "instant" }), y); await wait(60); }
  await wait(200);
  const bad = await page.evaluate(() => {
    const found = [], ids = [...document.querySelectorAll("[id]")].map((n) => n.id);
    if (document.querySelectorAll("h1").length !== 1) found.push("not one h1");
    let level = 1;
    for (const h of document.querySelectorAll("h1,h2,h3,h4")) { const now = +h.tagName[1]; if (now > level + 1) found.push(`${h.tagName} after h${level}: ${h.textContent}`); level = now; }
    for (const node of document.querySelectorAll("button, a")) if (!(node.getAttribute("aria-label") || node.textContent.trim())) found.push(`no name: ${node.outerHTML.slice(0, 120)}`);
    for (const node of document.querySelectorAll('a[href^="#"]')) if (!document.getElementById(node.getAttribute("href").slice(1))) found.push(`leads nowhere: ${node.getAttribute("href")}`);
    for (const node of document.images) if (node.offsetWidth && node.getBoundingClientRect().left < innerWidth && !node.closest(".is-whole") && (!node.complete || !node.naturalWidth)) found.push(`not loaded: ${node.src}`);
    for (const id of new Set(ids)) if (ids.filter((x) => x === id).length > 1) found.push(`the id ${id} is used twice`);
    if (![...document.fonts].some((font) => font.family.includes("Onest") && font.status === "loaded")) found.push("Onest is not loaded");
    return found;
  });
  for (const text of bad) wrong(`${path}: ${text}`);
  if ((await page.context().cookies()).length) wrong(`${path}: cookies`);
  await page.context().close();
}

/** Follows the system, also when it changes. ?theme= shows the other one. */
async function theme() {
  const page = await open("/", { colorScheme: "light" }), paint = () => page.evaluate(() => getComputedStyle(document.documentElement).backgroundColor), light = await paint();
  await page.emulateMedia({ colorScheme: "dark" }); const dark = await paint();
  await page.goto(`${base}/?theme=light`); const kept = await paint();
  if (light === dark || kept !== light) wrong(`theme: ${light}, ${dark}, ?theme=light ${kept}`);
  report.push(`theme: ${light} and ${dark}`);
  await page.context().close();
}

/** Every cat of the row moves in its own way. A pressed one takes the next color. With less motion nobody moves. */
async function cats() {
  const open9 = async (options) => { const page = await open("/", options); await page.evaluate(() => document.querySelector(".cats").scrollIntoView({ block: "center", behavior: "instant" })); return page; };
  const shapes = (page) => page.evaluate(() => [...document.querySelectorAll(".cats .cat")].map((cat) => cat.innerHTML));
  const [moving, calm] = await Promise.all([open9({}), open9({ reducedMotion: "reduce" })]), seen = Array.from({ length: 9 }, () => new Set()), still = await shapes(calm);
  for (let i = 0; i < 40; i++) { (await shapes(moving)).forEach((shape, at) => seen[at].add(shape)); await wait(200); }
  seen.forEach((set, i) => { if (set.size < 8) wrong(`cat ${i + 1} hardly moves: ${set.size} pictures in 8 s`); });
  if (JSON.stringify(still) !== JSON.stringify(await shapes(calm))) wrong("less motion: a cat of the row moves");
  const color = () => moving.evaluate(() => getComputedStyle(document.querySelector(".cat-button")).color), was = await color();
  await moving.click(".cat-button"); await wait(500);
  if ((await color()) === was) wrong("a pressed cat keeps its color");
  report.push(`cats: ${seen.map((set) => set.size).join(", ")} different pictures of 40`);
  await moving.context().close(); await calm.context().close();
}

/** A stroke paints the row, the page breaks and comes back as it was. A press or a key ends it sooner, with less motion nothing flies. */
async function glass() {
  const phoneWay = [0, 1, 2, 5, 4, 3, 6, 7, 8], wideWay = [0, 1, 2, 3, 4, 5, 6, 7, 8];
  const run = async (name, options, way, isSkipped) => {
    const page = await open("/", options);
    await page.evaluate(() => document.querySelector(".cats").scrollIntoView({ block: "center", behavior: "instant" })); await wait(300);
    const state = () => page.evaluate(() => ({ top: scrollY, html: document.querySelector("main").innerText, left: document.querySelectorAll(".glass").length, colors: new Set([...document.querySelectorAll("#root .cat-button")].map((cat) => cat.dataset.accent)).size }));
    const was = await state(), spots = await page.evaluate(() => [...document.querySelectorAll(".cat-button")].map((cat) => { const r = cat.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; }));
    await page.mouse.move(...spots[way[0]]); await page.mouse.down();
    for (const i of way.slice(1)) await page.mouse.move(...spots[i], { steps: 2 });
    await page.mouse.up(); const start = Date.now();
    await page.waitForSelector(".glass", { state: "attached", timeout: 3000 }).catch(() => wrong(`glass, ${name}: nothing happens`));
    const isCalm = options.reducedMotion === "reduce";
    if (!isCalm) await page.waitForSelector(".glass.is-broken", { state: "attached", timeout: 5000 }).catch(() => wrong(`glass, ${name}: the page does not break`));
    const shards = await page.evaluate(() => document.querySelectorAll(".glass-shard").length);
    if (isCalm ? shards : shards < 12 || shards > 60) wrong(`glass, ${name}: ${shards} shards`);
    if (isSkipped) await page.keyboard.press("Escape");
    await page.waitForFunction(() => !document.querySelector(".glass"), null, { timeout: 12000 }).catch(() => {});
    const now = await state(), took = (Date.now() - start) / 1000;
    if (now.left) wrong(`glass, ${name}: the page is not back`);
    if (now.colors !== 1 || now.top !== was.top || now.html !== was.html) wrong(`glass, ${name}: the page is not the same after it`);
    if (isSkipped && took > 4) wrong(`glass, ${name}: Escape does not end it`);
    report.push(`glass, ${name}: ${shards} shards, ${took.toFixed(1)} s`);
    await page.context().close();
  };
  await Promise.all([run("wide", {}, wideWay), run("phone", { width: 390, height: 844 }, phoneWay), run("Escape", {}, wideWay, true), run("less motion", { reducedMotion: "reduce" }, wideWay)]);
}

async function menu() {
  const page = await open("/", { width: 390, height: 844, ...phone });
  await page.tap(".nav-menu"); await wait(100);
  if (!(await page.isVisible("#menu"))) wrong("the menu does not open");
  await page.tap('#menu a[href="#privacy"]'); await wait(2500); // a smooth way through the whole page
  const top = await page.evaluate(() => document.getElementById("privacy").getBoundingClientRect().top);
  if ((await page.isVisible("#menu")) || top < 0 || top > 200) wrong(`the menu does not lead to the section: ${top}`);
  await page.context().close();
}

/** First visit: the browser's language at "/", the remembered one next time, and /ru/ stays as it is. */
async function visits() {
  const cases = [["/", { locale: "ru-RU" }, "ru"], ["/", { locale: "de-DE" }, "en"], ["/ru/", { locale: "en-US" }, "ru"], ["/", { locale: "ru-RU", storage: { "mewshelf.lang": "en" } }, "en"], ["/", { locale: "en-US", storage: { "mewshelf.lang": "ru" } }, "ru"]];
  await Promise.all(cases.map(async ([path, options, expected]) => {
    const page = await open(path, options), lang = await page.evaluate(() => document.documentElement.lang);
    if (lang !== expected) wrong(`first visit ${path} ${JSON.stringify(options)}: ${lang}, not ${expected}`);
    await page.context().close();
  }));
}

/** Search engines and people without scripts get finished pages. */
function documents() {
  for (const [lang, file, path] of [["en", "dist/index.html", "/"], ["ru", "dist/ru/index.html", "/ru/"]]) {
    const html = readFileSync(file, "utf8"), has = (text) => { if (!html.includes(text)) wrong(`${file}: no ${text}`); };
    has(`<html lang="${lang}">`); has(`<link rel="canonical" href="https://mewshelf.com${path}">`); has('hreflang="en"'); has('hreflang="ru"'); has('hreflang="x-default"'); has(`og-${lang}.png`); has("<h1"); has('as="font"');
    if (/<!--(\w+)-->/.test(html)) wrong(`${file}: an unfilled place`);
    if (!existsSync(`dist/og-${lang}.png`)) wrong(`no dist/og-${lang}.png: npm run cards`);
  }
}

/** Colors and sizes come only from the tokens. */
function tokens() {
  const css = readFileSync("src/styles/index.css", "utf8").replace(/\/\*[\s\S]*?\*\//g, "").replace(/@media[^{]+/g, "");
  for (const [found] of css.matchAll(/#[0-9a-f]{3,8}\b|rgba?\(|\b[1-9]\d*(\.\d+)?(px|rem|em)\b/gi)) wrong(`index.css: ${found} is not a token`);
}

documents(); tokens();
const sizes = [[320, 640], [360, 720], [390, 844], [430, 932], [640, 900], [768, 1024], [1099, 800], [1100, 800], [1280, 800], [1440, 900], [1920, 1080]];
await Promise.all([language({}, "computer"), language({ width: 390, height: 780, ...phone }, "phone"), language({ reducedMotion: "reduce" }, "less motion"), manners("/"), manners("/ru/"), theme(), cats(), glass(), menu(), visits()]);
await Promise.all(sizes.flatMap(([w, h]) => [fits("/", w, h), fits("/ru/", w, h)]));
report.push(`widths: ${sizes.map(([w]) => w).join(", ")}, both languages`);
await browser.close(); close();
console.log(report.join("\n"));
console.log(problems.length ? `\n${problems.length} problems:\n${problems.join("\n")}` : "\nno problems");
process.exit(problems.length ? 1 : 0);
