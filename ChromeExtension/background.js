const SERVER = "http://127.0.0.1:47615";
const t = (key) => chrome.i18n.getMessage(key);

async function post(path, body, seconds = 8) {
  const response = await fetch(`${SERVER}/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Polka": "1" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(seconds * 1000),
  });
  if (!response.ok) throw new Error(response.status);
  return response.json();
}

// MARK: Сохранение страниц

// Снимок и текст открытой вкладки: так сохраняются и страницы, доступные только после входа.
async function look(tab) {
  const [image, text] = await Promise.all([
    chrome.tabs.captureVisibleTab(tab.windowId, { format: "jpeg", quality: 88 }).catch(() => undefined),
    chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => (document.querySelector("main, article") ?? document.body)?.innerText.replace(/\s+/g, " ").slice(0, 40000),
    }).then(([frame]) => frame?.result).catch(() => undefined),
  ]);
  return { image, text };
}

// Чем кончилось сохранение. Слова и картинку к этому показывает окошко.
async function save(url, title, page = {}) {
  if (!/^https?:/.test(url ?? "")) return { state: "unsupported" };
  try {
    const { result, id } = await post("add", { url, title, ...page });
    return { state: { added: "saved", known: "known", highlighted: "highlighted" }[result] ?? "failed", id };
  } catch (error) {
    if (!(error instanceof TypeError)) return { state: "failed" };
    // Полка закрыта. По этой ссылке Chrome предложит её открыть, и страница сохранится.
    // Выделенный текст в ссылку не помещаем, чтобы он не остался в истории.
    return { state: "closed", link: page.highlight ? undefined : `polka://add?url=${encodeURIComponent(url)}&title=${encodeURIComponent(title ?? "")}` };
  }
}

// Сохраняем здесь, а не в окошке: его можно закрыть сразу, и страница всё равно дойдёт.
let job;

async function saveTab() {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  if (!tab) return { state: "failed" };
  return { title: tab.title, icon: tab.favIconUrl, ...await save(tab.url, tab.title, await look(tab)) };
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message.save) {
    const current = job ?? saveTab();
    job = undefined;
    current.then(reply, () => reply({ state: "failed" }));
  } else if (message.show) {
    post("show", { id: message.show }).then(() => reply(true), () => reply(false));
  }
  return true;
});

// Из меню окошко открываем сами. Старый Chrome этого не умеет, тогда отвечаем значком.
function present(work, tab) {
  job = work;
  chrome.action.openPopup().catch(async () => {
    job = undefined;
    const { state } = await work;
    badge(tab, state === "saved" || state === "highlighted" ? "✓" : state === "known" ? "•" : "!", t(state));
  });
}

// Выделенный текст с переносами строк. Chrome сам отдаёт его одной строкой, поэтому сначала спрашиваем страницу.
async function selection(info, tab) {
  const own = await chrome.scripting.executeScript({
    target: { tabId: tab.id, frameIds: [info.frameId ?? 0] },
    func: () => String(getSelection()),
  }).then(([frame]) => frame?.result).catch(() => undefined);
  return (own?.trim() || info.selectionText || "").slice(0, 5000);
}

function badge(tab, text, title) {
  const tabId = tab.id;
  chrome.action.setBadgeBackgroundColor({ tabId, color: "#141414" });
  chrome.action.setBadgeTextColor({ tabId, color: "#ffffff" });
  chrome.action.setBadgeText({ tabId, text });
  chrome.action.setTitle({ tabId, title });
  setTimeout(() => {
    chrome.action.setBadgeText({ tabId, text: "" }).catch(() => {});
    chrome.action.setTitle({ tabId, title: t("name") }).catch(() => {});
  }, 3000);
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: "link", title: t("saveLink"), contexts: ["link"] });
    chrome.contextMenus.create({ id: "highlight", title: t("saveHighlight"), contexts: ["selection"] });
  });
});

chrome.contextMenus.onClicked.addListener((info, tab) => {
  present(info.menuItemId === "link" ? saveLink(info.linkUrl) : saveSelection(info, tab), tab);
});

async function saveLink(url) {
  return { title: url, ...await save(url) };
}

async function saveSelection(info, tab) {
  const [page, highlight] = await Promise.all([look(tab), selection(info, tab)]);
  return { title: highlight, icon: tab.favIconUrl, ...await save(tab.url, tab.title, { ...page, highlight }) };
}

// MARK: Синхронизация закладок. Список уходит в Полку, только если человек включил её в настройках.

// Полка обновила файлы расширения: перечитываем их, но ради каждой версии только раз.
async function renew(version) {
  const { renewed } = await chrome.storage.local.get("renewed");
  if (!version || version === chrome.runtime.getManifest().version || version === renewed) return;
  await chrome.storage.local.set({ renewed: version });
  chrome.runtime.reload();
}

let running = false;
let again = false;

async function sync() {
  if (running) { again = true; return; }
  running = true;
  try {
    let { client } = await chrome.storage.local.get("client");
    if (!client) {
      client = crypto.randomUUID();
      await chrome.storage.local.set({ client });
    }
    const { dirty = true } = await chrome.storage.session.get("dirty");
    const { want, version } = await post("sync", { client, dirty });
    if (!want) return renew(version);
    await chrome.storage.session.set({ dirty: false });
    // Второй и третий раз нужны, чтобы Полка увидела, что её просьбы выполнены.
    for (let round = 0; round < 3; round++) {
      const { want, commands = [] } = await post("sync", { client, can: ["rename"], items: flatten(await chrome.bookmarks.getTree()) }, 15);
      if (!want || !commands.length) break;
      places.clear();
      for (const command of commands) await run(command).catch(() => {});
    }
  } catch {
    // Полка закрыта: попробуем в другой раз, а изменения запомним.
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

// Папку переименовали в Полке. Она остаётся на своём месте, даже если лежит на панели закладок.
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

for (const event of ["onCreated", "onRemoved", "onChanged", "onMoved"]) chrome.bookmarks[event].addListener(changed);
chrome.bookmarks.onImportBegan.addListener(() => { importing = true; });
chrome.bookmarks.onImportEnded.addListener(() => { importing = false; changed(); });
chrome.alarms.onAlarm.addListener(sync);
chrome.alarms.get("sync").then((alarm) => alarm ?? chrome.alarms.create("sync", { periodInMinutes: 1 }));
chrome.runtime.onStartup.addListener(sync);
