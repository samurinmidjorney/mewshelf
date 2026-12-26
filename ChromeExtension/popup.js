const t = (key) => chrome.i18n.getMessage(key);
const [title, note, button, page] = ["h1", "p", "button", "#page image"].map((name) => document.querySelector(name));
const wait = (ms) => new Promise((done) => setTimeout(done, ms));

function say(state, text) {
  document.body.dataset.state = state;
  title.textContent = t(state);
  if (text !== undefined) note.textContent = text;
}

function offer(label, action) {
  button.textContent = t(label);
  button.onclick = action;
}

// Закрываем окошко сами, но не под курсором.
async function leave(ms) {
  await wait(ms);
  while (document.body.matches(":hover")) await wait(400);
  window.close();
}

async function start() {
  document.documentElement.lang = chrome.i18n.getUILanguage();
  say("saving", "");
  // Даём коту вынырнуть, даже если Полка ответила мгновенно.
  const [result] = await Promise.all([chrome.runtime.sendMessage({ save: true }), wait(480)]);
  const { state, id, link, icon } = result ?? { state: "failed" };
  if (icon) page.setAttribute("href", icon);
  say(state, result?.title ?? "");

  if (["saved", "known", "highlighted"].includes(state)) {
    document.body.classList.add("landed");
    if (id) offer("show", async () => { await chrome.runtime.sendMessage({ show: id }); window.close(); });
    await wait(340);
    document.body.classList.add("happy");
    return leave(3200);
  }
  if (state === "closed") {
    if (!link) { note.textContent = t("again"); return; }
    offer("open", async () => { await chrome.tabs.update({ url: link }); window.close(); });
    return;
  }
  note.textContent = "";
  leave(3200);
}

start();
