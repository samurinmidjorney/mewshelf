const SERVER = "http://127.0.0.1:47615";
const DOWNLOAD = "https://github.com/samurinmidjorney/mewshelf/releases/latest";
const t = (key) => chrome.i18n.getMessage(key);

async function post(path, body, seconds = 8) {
  const response = await fetch(`${SERVER}/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Mewshelf": "1" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(seconds * 1000),
  });
  if (!response.ok) throw new Error(response.status);
  // Кто уже встречался с Mewshelf, тому не предлагаем его скачать.
  if (!hasMet) chrome.storage.local.set({ hasMet: hasMet = true });
  return response.json();
}
let hasMet = false;

// MARK: Сохранение страниц

const pause = (ms) => new Promise((done) => setTimeout(done, ms));
// Ни одна страница не должна задержать сохранение: чего не успели, без того и обойдёмся.
const within = (ms, work) => Promise.race([work, pause(ms)]).catch(() => undefined);

const inPage = (tab, func, frame = 0) => chrome.scripting
  .executeScript({ target: { tabId: tab.id, frameIds: [frame] }, func, injectImmediately: true })
  .then(([result]) => result?.result);

// Выполняется на странице. Главный текст ставим первым: на GitHub перед описанием проекта стоят меню и список файлов.
// Так же читает страницы и сам Mewshelf: App/Services/PageCapture.swift
function readPage() {
  const clean = (e) => (e?.innerText ?? "").replace(/\s+/g, " ").trim();
  const kinds = "article, [itemprop=articleBody], .markdown-body";
  const all = clean(document.querySelector("main, article") ?? document.body);
  const articles = [...document.querySelectorAll(kinds)].filter((e) => !e.parentElement?.closest(kinds));
  const [first, second] = articles.map(clean).sort((a, b) => b.length - a.length);
  // Несколько похожих статей подряд означают ленту: у неё главного текста нет.
  const isFeed = !first || first.length < 300 || first.length < 2 * (second?.length ?? 0) || all.startsWith(first);
  return (isFeed ? all : first + " " + all.replace(first, () => "")).slice(0, 40000);
}

// Что сейчас сохраняют: по вкладкам. Карточка спрашивает об этом, когда открывается.
const jobs = new Map();
let latest;

async function ask(tab, task = {}) {
  // Второе нажатие на кота закрывает карточку.
  if (await within(400, inPage(tab, () => globalThis.mewshelfCard?.close() ?? false))) return;
  const isPage = !task.url;
  // Снимок делаем до того, как карточка закроет часть страницы.
  const image = isPage && await within(1500, chrome.tabs.captureVisibleTab(tab.windowId, { format: "jpeg", quality: 88 }));
  const text = isPage && within(1500, inPage(tab, readPage));
  const job = { url: tab.url, title: tab.title, icon: tab.favIconUrl, ...task, page: Promise.resolve(text).then((text) => ({ image: image || undefined, text: text || undefined })) };
  const ready = new Promise((done) => { job.ready = () => done(true); });
  jobs.set(tab.id, job);
  latest = job;
  const shown = await within(1500, chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["card.js"], injectImmediately: true }));
  if (shown && await within(1200, ready)) return;
  // На служебных страницах браузера карточку показать нельзя: открываем обычное окошко.
  await within(400, inPage(tab, () => globalThis.mewshelfCard?.close()));
  jobs.delete(tab.id);
  await openWindow();
}

async function openWindow() {
  try {
    await chrome.action.setPopup({ popup: "popup.html" });
    await chrome.action.openPopup();
  } catch {
    await chrome.windows.create({ type: "popup", url: "popup.html", width: 340, height: 420 });
  } finally {
    chrome.action.setPopup({ popup: "" });
  }
}

// Сохраняем здесь, а не в карточке: вкладку можно сразу закрыть, и страница всё равно дойдёт.
async function save(body) {
  const { result, id } = await post("add", body, 20);
  if (result === "error") return { error: "failed" };
  return { result, id };
}

const answers = {
  job: (job) => {
    job?.ready();
    if (!job || !/^https?:/.test(job.url ?? "")) return { isUnsupported: true };
    const { url, title, icon, highlight } = job;
    return { url, title, icon, highlight };
  },
  // Снимок отдаём карточке и больше не держим.
  page: async (job) => { const page = await job?.page; if (job) job.page = undefined; return page; },
  folders: (job, url) => post("folders", { url }, 4),
  save: (job, body) => save(body),
  show: (job, id) => post("show", { id }),
  // Этот адрес открывает Mewshelf, а страница остаётся на месте.
  // Из магазина расширение ставят и те, у кого Mewshelf ещё нет. В Safari оно приходит вместе с ним.
  isNew: async () => ({ isNew: location.protocol === "chrome-extension:" && !(await chrome.storage.local.get("hasMet")).hasMet }),
  download: () => chrome.tabs.create({ url: DOWNLOAD }).then(() => true),
  launch: (job, _, tab) => (tab ? chrome.tabs.update(tab.id, { url: "mewshelf://open" }) : chrome.tabs.update({ url: "mewshelf://open" })).then(() => true),
  size: (job, height, tab) => tab && chrome.tabs.sendMessage(tab.id, { mewshelfHeight: height }, { frameId: 0 }).catch(() => {}),
  close: (job, _, tab) => tab && chrome.tabs.sendMessage(tab.id, { mewshelfClose: true }, { frameId: 0 }).catch(() => {}),
};

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  const answer = answers[message.ask];
  if (!answer) return;
  // Пока человек выбирает папку, браузер может усыпить этот скрипт, и список jobs забудется. Поэтому карточка сама говорит, что она на странице.
  const tab = message.isCard ? sender.tab : undefined;
  Promise.resolve().then(() => answer(tab ? jobs.get(tab.id) : latest, message.value, tab)).then(
    (value) => reply(value ?? {}),
    // Mewshelf закрыт, думает слишком долго, не знает расширения из магазина или ответил ошибкой.
    (error) => reply({ error: error instanceof TypeError ? "closed" : error.name === "TimeoutError" ? "slow" : error.message === "403" ? "outdated" : "failed" }),
  );
  return true;
});

chrome.action.onClicked.addListener((tab) => ask(tab));

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: "link", title: t("saveLink"), contexts: ["link"] });
    chrome.contextMenus.create({ id: "highlight", title: t("saveHighlight"), contexts: ["selection"] });
  });
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId === "link") return ask(tab, { url: info.linkUrl, title: undefined, icon: undefined });
  // Выделенный текст с переносами строк. Браузер сам отдаёт его одной строкой, поэтому сначала спрашиваем страницу.
  const own = await within(800, inPage(tab, () => String(getSelection()), info.frameId ?? 0));
  ask(tab, { highlight: (own?.trim() || info.selectionText || "").slice(0, 5000) });
});

// MARK: Синхронизация закладок. Список уходит в Mewshelf, только если человек включил её в настройках.

// Файлы расширения на диске обновились: перечитываем их, но ради каждой версии только раз.
async function renew() {
  const { version } = await fetch(chrome.runtime.getURL("manifest.json"), { cache: "no-store" }).then((response) => response.json());
  const { renewed } = await chrome.storage.local.get("renewed");
  if (version === chrome.runtime.getManifest().version || version === renewed) return;
  await chrome.storage.local.set({ renewed: version });
  chrome.runtime.reload();
}

// Расширение из папки Mewshelf. Если рядом поставили такое же из магазина, второй кот не нужен, а два обмена закладками мешают друг другу.
const FOLDER = "lhmfpcpdpcelpfljfjoaadfkpoiplbdp";

// Расширение из магазина просит уступить место и продолжает обмен с того, на чём остановилось прежнее.
async function replace() {
  if (chrome.runtime.id === FOLDER) return;
  const answer = await within(3000, chrome.runtime.sendMessage(FOLDER, { mewshelf: "replace" }));
  const { client } = await chrome.storage.local.get("client");
  if (answer?.client && !client) await chrome.storage.local.set({ client: answer.client });
}

// Уступаем только тому расширению, которое назвал сам Mewshelf.
async function leave(id) {
  const { client = "" } = await chrome.storage.local.get("client");
  const { store } = await post("sync", { client, dirty: false });
  if (id !== store) return;
  // Начатый обмен доводим до конца, а новый уже не начинаем.
  for (let i = 0; running && i < 10; i++) await pause(200);
  running = true;
  // Сначала ответ, потом удаление.
  setTimeout(() => chrome.management.uninstallSelf(), 300);
  return { client };
}

let running = false;
let again = false;

async function sync() {
  if (running) { again = true; return; }
  running = true;
  try {
    await replace();
    let { client } = await chrome.storage.local.get("client");
    if (!client) {
      client = crypto.randomUUID();
      await chrome.storage.local.set({ client });
    }
    const { dirty = true } = await chrome.storage.session.get("dirty");
    const { want } = await post("sync", { client, dirty });
    if (!want) return;
    await chrome.storage.session.set({ dirty: false });
    // Второй и третий раз нужны, чтобы Mewshelf увидел, что его просьбы выполнены.
    for (let round = 0; round < 3; round++) {
      const { want, commands = [] } = await post("sync", { client, can: ["rename"], items: flatten(await chrome.bookmarks.getTree()) }, 15);
      if (!want || !commands.length) break;
      places.clear();
      for (const command of commands) await run(command).catch(() => {});
    }
  } catch {
    // Mewshelf закрыт: попробуем в другой раз, а изменения запомним.
    await chrome.storage.session.set({ dirty: true });
  } finally {
    running = false;
    if (again) { again = false; schedule(); }
  }
}

function rootName(node, index) {
  const kinds = { "bookmarks-bar": "bar", other: "other", mobile: "mobile" };
  return kinds[node.folderType] ?? { 1: "bar", 2: "other", 3: "mobile" }[node.id] ?? (index === 0 ? "bar" : "mobile");
}

function flatten([top]) {
  const items = [];
  const walk = (node, path, root) => {
    if (node.unmodifiable) return;
    if (node.url) {
      if (/^https?:/.test(node.url)) items.push({ id: node.id, url: node.url, title: node.title, path, root, added: node.dateAdded });
      return;
    }
    for (const child of node.children ?? []) walk(child, child.url ? path : [...path, child.title], root);
  };
  top.children.forEach((root, index) => {
    for (const child of root.children ?? []) walk(child, child.url ? [] : [child.title], rootName(root, index));
  });
  return items;
}

async function otherRoot() {
  const [top] = await chrome.bookmarks.getTree();
  return top.children.find((node, index) => rootName(node, index) === "other") ?? top.children[top.children.length - 1];
}

// Найденные папки помним на время одного обмена, чтобы не читать всё дерево ради каждой закладки.
const places = new Map();

// Папка по названиям. Ищем в обоих корнях, недостающее создаём там, где закладка лежала, а для новой в «Других закладках».
async function folder(path, home) {
  const key = JSON.stringify([path.map((title) => title.toLowerCase()), path.length ? home : null]);
  if (!places.has(key)) places.set(key, await findFolder(path, home));
  return places.get(key);
}

async function findFolder(path, home) {
  const [top] = await chrome.bookmarks.getTree();
  const other = await otherRoot();
  if (!path.length) return other.id;
  let best = { node: top.children.find((root) => root.id === home) ?? other, depth: 0 };
  for (const root of top.children) {
    let node = root, depth = 0;
    while (depth < path.length) {
      const next = (node.children ?? []).find((n) => !n.url && n.title.toLowerCase() === path[depth].toLowerCase());
      if (!next) break;
      node = next;
      depth++;
    }
    if (depth > best.depth) best = { node, depth };
  }
  let { id } = best.node;
  for (const title of path.slice(best.depth)) id = (await chrome.bookmarks.create({ parentId: id, title })).id;
  return id;
}

// Корень, в котором лежит закладка: панель, «Другие закладки» или закладки телефона.
async function rootOf(node) {
  while (node.parentId && node.parentId !== "0") [node] = await chrome.bookmarks.get(node.parentId);
  return node.id;
}

// Папку переименовали в Mewshelf. Она остаётся на своём месте, даже если лежит на панели закладок.
async function rename(path, title) {
  const [top] = await chrome.bookmarks.getTree();
  for (const root of top.children) {
    let found = [root];
    for (const name of path) found = found.flatMap((node) => (node.children ?? []).filter((n) => !n.url && n.title.toLowerCase() === name.toLowerCase()));
    for (const node of found) await chrome.bookmarks.update(node.id, { title });
  }
  places.clear();
}

// Папка, которая опустела из-за нашего переноса, больше не нужна. Непустую Chrome удалить не даст.
async function tidy(id) {
  const [node] = await chrome.bookmarks.get(id).catch(() => []);
  if (!node?.parentId || node.parentId === "0") return;
  if ((await chrome.bookmarks.getChildren(id)).length) return;
  await chrome.bookmarks.remove(id);
  places.clear();
  await tidy(node.parentId);
}

async function run({ op, id, url, title, path }) {
  if (op === "create") return chrome.bookmarks.create({ parentId: await folder(path ?? []), title, url });
  if (op === "rename") return rename(path, title);
  if (op === "title") return chrome.bookmarks.update(id, { title });
  const [node] = await chrome.bookmarks.get(id);
  if (op === "move") await chrome.bookmarks.move(id, { parentId: await folder(path ?? [], await rootOf(node)) });
  if (op === "remove") await chrome.bookmarks.remove(id);
  await tidy(node.parentId);
}

let timer;
function schedule() {
  clearTimeout(timer);
  timer = setTimeout(sync, 1500);
}

let importing = false;
async function changed() {
  if (importing) return;
  await chrome.storage.session.set({ dirty: true });
  schedule();
}

// Закладки держим одинаковыми только в браузерах на основе Chrome: в Safari их нет.
if (location.protocol === "chrome-extension:" && chrome.bookmarks) {
  for (const event of ["onCreated", "onRemoved", "onChanged", "onMoved"]) chrome.bookmarks[event].addListener(changed);
  chrome.bookmarks.onImportBegan.addListener(() => { importing = true; });
  chrome.bookmarks.onImportEnded.addListener(() => { importing = false; changed(); });
  chrome.alarms.onAlarm.addListener(() => { renew().catch(() => {}); sync(); });
  chrome.alarms.get("sync").then((alarm) => alarm ?? chrome.alarms.create("sync", { periodInMinutes: 1 }));
  if (chrome.runtime.id === FOLDER) {
    chrome.runtime.onMessageExternal.addListener((message, sender, reply) => {
      if (message?.mewshelf !== "replace") return;
      leave(sender.id).then(reply, () => reply());
      return true;
    });
  }
  chrome.runtime.onStartup.addListener(sync);
  chrome.runtime.onInstalled.addListener(sync);
}
