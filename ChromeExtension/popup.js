const t = (key) => chrome.i18n.getMessage(key);
const $ = (id) => document.getElementById(id);
const [title, note, input] = ["h1", "p", "input"].map((name) => document.querySelector(name));
const [main, cancel, list] = [$("main"), $("cancel"), $("list")];
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const isCard = location.hash === "#card";
document.body.classList.toggle("card", isCard);

const send = (ask, value) => chrome.runtime.sendMessage({ ask, value, isCard }).then((answer) => answer ?? {}, () => ({ error: "failed" }));
const close = () => (isCard ? send("close") : window.close());
// Карточка на странице сама не знает высоты содержимого: сообщаем её после каждой перемены.
const fit = async () => { if (isCard) await send("size", Math.ceil(document.querySelector("main").getBoundingClientRect().height)); };

const shapes = {
  folder: "M5 4h4l3 3h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2",
  inbox: "M4 6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2zM4 13h3l3 3h4l3-3h3",
  plus: "M12 5v14M5 12h14",
  check: "M5 12l5 5L20 7",
};
function glyph(name, color) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg"), path = document.createElementNS(svg.namespaceURI, "path");
  svg.setAttribute("viewBox", "0 0 24 24");
  path.setAttribute("d", shapes[name]);
  if (color) svg.dataset.color = color;
  if (name === "check") svg.classList.add("check");
  svg.append(path);
  return svg;
}

let job = {}, page = {}, folders = [], saved;
// Куда сохранить: { id } это папка, { name } новая папка, пустой объект означает «Без папки».
let choice = {}, rows = [];

function say(state, heading, text = "", isLong = false) {
  document.body.dataset.state = state;
  title.textContent = heading;
  note.textContent = text;
  note.classList.toggle("long", isLong);
  $("choose").hidden = state !== "choose" && state !== "saving";
  $("show").hidden = true;
  document.querySelector("footer").hidden = state === "saved";
}

function buttons(label, action, other = t("cancel"), back = close) {
  main.hidden = !label;
  main.textContent = label ?? "";
  main.onclick = action;
  main.disabled = false;
  cancel.textContent = other;
  cancel.onclick = back;
}

function cat(isHappy) {
  document.body.classList.add("cat");
  if (isHappy) setTimeout(() => document.body.classList.add("happy"), 420);
}

// MARK: Папки

const plain = (text) => text.toLowerCase().replaceAll("ё", "е").trim();
const same = (a, b) => a.id === b.id && a.name === b.name;

function parents(index) {
  const path = [];
  for (let i = index - 1, depth = folders[index].depth; i >= 0 && depth > 0; i--) if (folders[i].depth < depth) { path.unshift(folders[i].name); depth = folders[i].depth; }
  return path.join(" / ");
}

function draw() {
  const query = input.value.trim(), key = plain(query);
  if (key) {
    rows = folders.map((folder, i) => ({ id: folder.id, title: folder.name, color: folder.color, hint: parents(i) })).filter((row) => plain(row.title).includes(key));
    rows.sort((a, b) => plain(b.title).startsWith(key) - plain(a.title).startsWith(key));
    if (!rows.some((row) => plain(row.title) === key)) rows.push({ name: query, title: t("create").replace("%", () => query), shape: "plus" });
  } else {
    rows = [{ title: t("noFolder"), shape: "inbox" }, ...folders.map((folder) => ({ id: folder.id, title: folder.name, color: folder.color, depth: folder.depth }))];
  }
  if (!rows.some((row) => same(row, choice))) choice = rows[0];
  list.replaceChildren(...rows.map((row, i) => {
    const item = document.createElement("li"), name = document.createElement("span");
    item.id = `row${i}`;
    item.role = "option";
    item.ariaSelected = String(same(row, choice));
    item.style.paddingLeft = `${10 + Math.min(row.depth ?? 0, 5) * 16}px`;
    name.textContent = row.title;
    item.append(glyph(row.shape ?? "folder", row.color), name);
    if (row.hint) { const hint = document.createElement("small"); hint.textContent = row.hint; item.append(hint); }
    item.append(glyph("check"));
    item.onclick = () => { choice = row; draw(); input.focus(); };
    item.ondblclick = save;
    return item;
  }));
  const index = rows.findIndex((row) => same(row, choice));
  input.setAttribute("aria-activedescendant", `row${index}`);
  list.children[index]?.scrollIntoView({ block: "nearest" });
  // Уже сохранённую страницу переносим, только когда выбрана другая папка.
  if (saved && document.body.dataset.state === "choose") main.disabled = !job.highlight && (choice.id ?? null) === (saved.folder ?? null) && !choice.name;
}

function step(delta) {
  const index = rows.findIndex((row) => same(row, choice));
  choice = rows[Math.min(Math.max(index + delta, 0), rows.length - 1)];
  draw();
}

// MARK: Что видит человек

function host(url) {
  try { return new URL(url).host.replace(/^www\./, ""); } catch { return url; }
}

function choose() {
  const text = job.highlight ? `«${job.highlight.replace(/\s+/g, " ")}»` : job.title || job.url;
  say("choose", text, saved && !job.highlight ? t("known") : job.title || job.highlight ? host(job.url) : "");
  buttons(saved && !job.highlight ? t("move") : t("save"), save);
  if (saved && !job.highlight) { $("show").hidden = false; }
  input.placeholder = t("find");
  input.ariaLabel = t("find");
  list.style.minHeight = "";
  draw();
  // При поиске строк становится меньше, но кнопки остаются на месте.
  list.style.minHeight = `${list.getBoundingClientRect().height}px`;
  // Safari разрешает поставить курсор, только когда карточка уже получила клавиатуру от страницы.
  fit().then(() => input.focus());
  input.focus();
}

async function load() {
  const answer = await send("folders", job.url);
  if (answer.error === "closed") return closed();
  // Старая Полка ещё не умеет отдавать папки: сохранить страницу всё равно можно.
  folders = answer.folders ?? [];
  saved = answer.saved;
  choice = saved?.folder ? { id: saved.folder } : {};
  choose();
}

async function save() {
  if (main.disabled || document.body.dataset.state !== "choose") return;
  const place = choice;
  document.body.dataset.state = "saving";
  main.disabled = true;
  main.textContent = t("saving");
  const { image, text } = await page, { url, title, highlight } = job;
  const moves = saved && (place.name || (place.id ?? null) !== (saved.folder ?? null)) ? true : undefined;
  const { result, id, error } = await send("save", { url, title, highlight, image, text, folder: place.id, newFolder: place.name, move: moves });
  if (error === "closed") return closed();
  if (error) return failed(error);
  // Полка ответила «known», если страницу успели сохранить раньше.
  say("saved", t({ highlighted: "highlighted", moved: "moved", known: "known" }[result] ?? "saved"), place.name ?? folders.find((folder) => folder.id === place.id)?.name ?? t("noFolder"));
  if (id) { saved = { id }; $("show").hidden = false; }
  cat(true);
  fit();
  await wait(2600);
  while (document.body.matches(":hover")) await wait(300);
  close();
}

function failed(error) {
  say("failed", t("failed"), t(error === "slow" ? "slow" : "failedHint"), true);
  buttons(t("again"), choose);
  fit();
}

async function closed() {
  say("closed", t("closed"), t("closedHint"), true);
  cat(false);
  let isWaiting = false;
  buttons(t("open"), async () => {
    send("launch");
    if (isWaiting) return;
    isWaiting = true;
    // Полка запускается несколько секунд. Как только ответит, продолжаем с того же места.
    for (let i = 0; i < 120; i++) {
      await wait(500);
      const { error } = await send("folders", job.url);
      if (!error) { document.body.classList.remove("cat"); return load(); }
    }
    isWaiting = false;
  });
  fit();
}

// MARK: Начало

async function start() {
  document.documentElement.lang = chrome.i18n.getUILanguage();
  $("show").textContent = t("show");
  $("show").onclick = async () => { await send("show", saved.id); close(); };
  job = await send("job");
  if (job.isUnsupported || !job.url) {
    say("unsupported", t("unsupported"), t("unsupportedHint"), true);
    cat(false);
    buttons(undefined, undefined, t("close"));
    return fit();
  }
  $("letter").textContent = host(job.url)[0] ?? "";
  if (job.icon) {
    $("icon").onload = () => { $("icon").hidden = false; $("letter").hidden = true; };
    $("icon").src = job.icon;
  }
  // Снимок и текст страницы забираем сразу: карточка держит их у себя, пока человек выбирает папку.
  page = send("page");
  await load();
}

input.addEventListener("input", () => { choice = {}; draw(); });
addEventListener("keydown", (event) => {
  if (event.isComposing) return;
  if (event.key === "Escape") { event.preventDefault(); if (input.value) { input.value = ""; draw(); } else close(); }
  if (event.key === "ArrowDown" || event.key === "ArrowUp") { event.preventDefault(); step(event.key === "ArrowDown" ? 1 : -1); }
  if (event.key === "Enter" && event.target.tagName !== "BUTTON") { event.preventDefault(); save(); }
  // Safari не всегда даёт поставить курсор заранее. Тогда он появится с первой же буквой, и она не потеряется.
  if (event.key.length === 1 && !event.metaKey && !event.ctrlKey) input.focus();
});

start();
