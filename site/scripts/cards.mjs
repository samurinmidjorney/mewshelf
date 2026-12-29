// The pictures for links in messengers and social networks, 1200 × 630, made from the first screen itself: npm run build && npm run cards && npm run build
import { launch } from "./chromium.mjs";
import { serve } from "./serve.mjs";

const { base, close } = await serve(), browser = await launch();
await Promise.all([["en", "/"], ["ru", "/ru/"]].map(async ([lang, path]) => {
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, locale: lang, colorScheme: "light", reducedMotion: "reduce" });
  await page.goto(base + path, { waitUntil: "networkidle" });
  await page.addStyleTag({ content: ".nav, .hero-actions { display: none !important } .hero { --edge: var(--site-size-64) } .hero > * + * { margin-top: var(--site-space-48) !important }" });
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: `public/og-${lang}.png` });
}));
await browser.close(); close();
console.log("public/og-en.png, public/og-ru.png");
