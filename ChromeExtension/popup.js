const t = (key) => chrome.i18n.getMessage(key);
const $ = (id) => document.getElementById(id);
const [title, note, input] = ["h1", "p span", "input"].map((name) => document.querySelector(name));
const [main, cancel, list] = [$("main"), $("cancel"), $("list")];
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const isCard = location.hash === "#card";
document.body.classList.toggle("card", isCard);

const send = (ask, value) => chrome.runtime.sendMessage({ ask, value, isCard }).then((answer) => answer ?? {}, () => ({ error: "failed" }));
const close = () => (isCard ? send("close") : window.close());
// Карточка на странице сама не знает высоты содержимого: сообщаем её после каждой перемены.
const fit = async () => { if (isCard) await send("size", Math.ceil(document.querySelector("main").getBoundingClientRect().height)); };
// Пока страница не разместила карточку, браузер считает её ширину равной 300, как у пустой рамки. Заголовок тогда переносится зря, и снизу остаётся лишнее место.
let width = innerWidth;
if (isCard && width === 300) document.body.style.width = "320px";
addEventListener("resize", () => {
  if (!isCard || innerWidth === width) return;
  width = innerWidth;
  document.body.style.width = "";
  if (document.body.dataset.state) fit();
});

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
// Куда сохранить: { id } это папка, { name } новая папка. По key узнаём строку списка.
const nowhere = { key: "none" };
let choice = nowhere, rows = [];
// Новую папку называют прямо в её строке.
const field = document.createElement("input");
field.maxLength = 60;
field.autocomplete = "off";
field.spellcheck = false;

function say(state, heading, text = "", isLong = false) {
  document.body.dataset.state = state;
  title.textContent = heading;
  note.textContent = text;
  note.parentElement.classList.toggle("long", isLong);
  note.parentElement.hidden = !text;
  $("icon").hidden = state !== "choose" || !$("icon").naturalWidth;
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

// MARK: Папки

const plain = (text) => text.toLowerCase().replaceAll("ё", "е").trim();

function parents(index) {
  const path = [];
  for (let i = index - 1, depth = folders[index].depth; i >= 0 && depth > 0; i--) if (folders[i].depth < depth) { path.unshift(folders[i].name); depth = folders[i].depth; }
  return path.join(" / ");
}

function draw() {
  const query = input.value.trim(), key = plain(query);
  if (key) {
    rows = folders.map((folder, i) => ({ key: folder.id, id: folder.id, title: folder.name, color: folder.color, hint: parents(i) })).filter((row) => plain(row.title).includes(key));
    rows.sort((a, b) => plain(b.title).startsWith(key) - plain(a.title).startsWith(key));
    if (!rows.some((row) => plain(row.title) === key)) rows.push({ key: "create", name: query, title: t("create").replace("%", () => query), shape: "plus" });
  } else {
    rows = [{ ...nowhere, title: t("noFolder"), shape: "inbox" }, { key: "new", title: t("newFolder"), shape: "plus" },
      ...folders.map((folder) => ({ key: folder.id, id: folder.id, title: folder.name, color: folder.color, depth: folder.depth }))];
  }
  choice = rows.find((row) => row.key === choice.key) ?? rows[0];
  const isNaming = choice.key === "new";
  if (isNaming) choice.name = field.value.trim();
  list.replaceChildren(...rows.map((row, i) => {
    const item = document.createElement("li"), isField = isNaming && row === choice, name = isField ? field : document.createElement("span");
    item.id = `row${i}`;
    item.role = "option";
    item.ariaSelected = String(row === choice);
    item.style.paddingLeft = `${10 + Math.min(row.depth ?? 0, 5) * 16}px`;
    if (!isField) name.textContent = row.title;
    item.append(glyph(row.shape ?? "folder", row.color), name);
    if (row.hint) { const hint = document.createElement("small"); hint.textContent = row.hint; item.append(hint); }
    item.append(glyph("check"));
    item.onclick = () => { if (isField) return field.focus(); field.value = ""; choice = row; draw(); (row.key === "new" ? field : input).focus(); };
    if (row.key !== "new") item.ondblclick = save;
    return item;
  }));
  const index = rows.indexOf(choice);
  input.setAttribute("aria-activedescendant", `row${index}`);
  list.children[index]?.scrollIntoView({ block: "nearest" });
  ready();
}

// Без названия новую папку не создать, а уже сохранённую страницу переносим, только когда выбрана другая папка.
function ready() {
  if (document.body.dataset.state !== "choose") return;
  main.disabled = choice.key === "new" ? !choice.name : !!saved && !job.highlight && (choice.id ?? null) === (saved.folder ?? null) && !choice.name;
}

function step(delta) {
  const index = Math.min(Math.max(rows.indexOf(choice) + delta, 0), rows.length - 1);
  field.value = "";
  choice = rows[index];
  draw();
  (choice.key === "new" ? field : input).focus();
}

// MARK: Что видит человек

function host(url) {
  try { return new URL(url).host.replace(/^www\./, ""); } catch { return url; }
}

function choose() {
  const text = job.highlight ? t("quote").replace("%", () => job.highlight.replace(/\s+/g, " ")) : job.title || job.url;
  say("choose", text, saved && !job.highlight ? t("known") : job.title || job.highlight ? host(job.url) : "");
  buttons(saved && !job.highlight ? t("move") : t("save"), save);
  if (saved && !job.highlight) { $("show").hidden = false; }
  input.placeholder = t("find");
  input.ariaLabel = t("find");
  field.placeholder = field.ariaLabel = t("newFolder");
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
  if (answer.error === "outdated") return outdated();
  // Старый Mewshelf ещё не умеет отдавать папки: сохранить страницу всё равно можно.
  folders = answer.folders ?? [];
  saved = answer.saved;
  choice = saved?.folder ? { key: saved.folder } : nowhere;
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
  if (error === "outdated") return outdated();
  if (error) return failed(error);
  // Mewshelf ответил «known», если страницу успели сохранить раньше.
  say("saved", t({ highlighted: "highlighted", moved: "moved", known: "known" }[result] ?? "saved"), place.name ?? folders.find((folder) => folder.id === place.id)?.name ?? t("noFolder"));
  if (id) { saved = { id }; $("show").hidden = false; }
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

const download = async () => { await send("download"); close(); };

// Расширение из магазина новее самого Mewshelf, и он его ещё не знает.
function outdated() {
  say("outdated", t("outdated"), t("outdatedHint"), true);
  buttons(t("download"), download);
  fit();
}

async function closed() {
  const { isNew } = await send("isNew");
  say("closed", t(isNew ? "needed" : "closed"), t(isNew ? "neededHint" : "closedHint"), true);
  let isWaiting = false;
  const open = async () => {
    send("launch");
    if (isWaiting) return;
    isWaiting = true;
    // Mewshelf запускается несколько секунд. Как только ответит, продолжаем с того же места.
    for (let i = 0; i < 120; i++) {
      await wait(500);
      const { error } = await send("folders", job.url);
      if (!error) return load();
    }
    isWaiting = false;
  };
  if (isNew) buttons(t("download"), download, t("open"), open); else buttons(t("open"), open);
  fit();
}

// MARK: Начало

const read = (file) => fetch(chrome.runtime.getURL(file), { cache: "no-store" }).then((response) => response.json()).catch(() => undefined);

// Файлы расширения обновились, а браузер держит в памяти прежнее. Вместе они не работают, поэтому просим его перечитать всё.
async function renewed() {
  const fresh = await read("manifest.json");
  if (!fresh || fresh.version === chrome.runtime.getManifest().version) return false;
  // Тексты у браузера тоже прежние, берём их из файлов.
  const locale = chrome.i18n.getMessage("@@ui_locale");
  const texts = await read(`_locales/${locale}/messages.json`) ?? await read(`_locales/${locale.split("_")[0]}/messages.json`) ?? await read("_locales/en/messages.json");
  say("renewed", texts?.renewed.message ?? "", texts?.renewedHint.message ?? "", true);
  document.querySelector("footer").hidden = true;
  fit();
  const reload = () => chrome.runtime.reload();
  addEventListener("pagehide", reload);
  await wait(2000);
  if (isCard) await Promise.race([close(), wait(300)]);
  reload();
  return true;
}

async function start() {
  document.documentElement.lang = chrome.i18n.getUILanguage();
  $("show").textContent = t("show");
  $("show").onclick = async () => { await send("show", saved.id); close(); };
  if (await renewed()) return;
  job = await send("job");
  if (job.isUnsupported || !job.url) {
    say("unsupported", t("unsupported"), t("unsupportedHint"), true);
    buttons(undefined, undefined, t("close"));
    return fit();
  }
  if (job.icon) {
    $("icon").onload = () => { $("icon").hidden = document.body.dataset.state !== "choose"; };
    $("icon").src = job.icon;
  }
  // Снимок и текст страницы забираем сразу: карточка держит их у себя, пока человек выбирает папку.
  page = send("page");
  await load();
}

input.addEventListener("input", () => { choice = nowhere; field.value = ""; draw(); });
field.addEventListener("input", () => { choice.name = field.value.trim(); ready(); });
addEventListener("keydown", (event) => {
  if (event.isComposing) return;
  if (event.key === "Escape") {
    event.preventDefault();
    if (choice.key === "new") { choice = nowhere; field.value = ""; draw(); input.focus(); } else if (input.value) { input.value = ""; draw(); } else close();
  }
  if (event.key === "ArrowDown" || event.key === "ArrowUp") { event.preventDefault(); step(event.key === "ArrowDown" ? 1 : -1); }
  if (event.key === "Enter" && event.target.tagName !== "BUTTON") { event.preventDefault(); save(); }
  // Safari не всегда даёт поставить курсор заранее. Тогда он появится с первой же буквой, и она не потеряется.
  if (event.key.length === 1 && !event.metaKey && !event.ctrlKey && event.target !== field) input.focus();
});

start();
