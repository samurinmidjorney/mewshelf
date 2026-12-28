// Скруглённая карточка поверх страницы. Внутри неё отдельный документ расширения: сайт не видит ни папок, ни того, что в ней набирают.
(() => {
  if (globalThis.mewshelfCard) return;
  const host = document.createElement("mewshelf-card");
  host.style.cssText = "all: initial !important; display: contents !important;";
  const root = host.attachShadow({ mode: "closed" });
  const dialog = document.createElement("dialog");
  dialog.style.cssText = `position: fixed; inset: 12px 12px auto auto; margin: 0; padding: 0; border: 0; outline: 0; box-sizing: border-box;
    width: 320px; max-width: calc(100vw - 24px); max-height: calc(100vh - 24px); height: 0; overflow: hidden; border-radius: 24px; background: transparent;
    box-shadow: 0 0 0 0.5px rgb(0 0 0 / 0.14), 0 4px 12px rgb(0 0 0 / 0.08), 0 18px 48px rgb(0 0 0 / 0.22); opacity: 0;`;
  const frame = document.createElement("iframe");
  // Изолированные сайты пускают к себе чужие документы только в таком виде.
  if (globalThis.crossOriginIsolated) frame.credentialless = true;
  frame.title = chrome.i18n.getMessage("name");
  frame.src = chrome.runtime.getURL("popup.html") + "#card";
  frame.style.cssText = "display: block; width: 100%; height: 100%; border: 0; color-scheme: light dark;";
  dialog.append(frame);
  root.append(dialog);
  try {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync("dialog::backdrop { background: transparent; }");
    root.adoptedStyleSheets = [sheet];
  } catch {}

  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  // Когда окно браузера закрыто другими, движение в нём замирает. Поэтому по истечении срока доводим его до конца сами.
  function move(frames, duration) {
    const animation = dialog.animate(frames, { duration: calm ? 0 : duration, easing: "cubic-bezier(0.2, 0.8, 0.2, 1)" });
    setTimeout(() => animation.finish(), duration + 60);
    return animation.finished;
  }
  let isOpen = false, isClosing = false;

  function resize(height) {
    const from = dialog.getBoundingClientRect().height;
    dialog.style.height = `${height}px`;
    if (isOpen) { if (Math.abs(from - height) > 1) move([{ height: `${from}px` }, { height: `${height}px` }], 220); return; }
    isOpen = true;
    dialog.style.opacity = 1;
    move([{ opacity: 0, transform: "translateY(-8px) scale(0.98)" }, { opacity: 1, transform: "none" }], 180);
    frame.focus();
  }

  function close() {
    if (isClosing) return true;
    isClosing = true;
    globalThis.mewshelfCard = globalThis.polkaCard = undefined;
    // Расширение могло обновиться, пока карточка открыта. Закрыться она всё равно должна.
    try { chrome.runtime.onMessage.removeListener(listen); } catch {}
    const isShown = dialog.style.opacity === "1";
    dialog.style.opacity = 0;
    move([{ opacity: isShown ? 1 : 0 }, { opacity: 0, transform: "translateY(-6px) scale(0.98)" }], 120).finally(() => { dialog.close(); host.remove(); });
    return true;
  }

  function listen(message) {
    const height = message.mewshelfHeight ?? message.polkaHeight;
    if (height) resize(height);
    if (message.mewshelfClose ?? message.polkaClose) close();
  }

  chrome.runtime.onMessage.addListener(listen);
  // Щелчок мимо карточки попадает в сам диалог, а щелчок внутри достаётся её документу.
  dialog.addEventListener("pointerdown", (event) => { if (event.target === dialog) close(); });
  dialog.addEventListener("cancel", (event) => { event.preventDefault(); close(); });
  document.documentElement.append(host);
  dialog.showModal();
  // Сразу после обновления с 0.9.0 фоновая часть расширения ещё прежняя и знает карточку как polkaCard.
  globalThis.mewshelfCard = globalThis.polkaCard = { close };
})();
