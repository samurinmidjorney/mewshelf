import { readFileSync } from "node:fs";

const figma = JSON.parse(readFileSync("design/figma.json", "utf8"));
/** The color of the browser bar is the color of the page, from the same tokens. */
const [light, dark] = figma.theme["theme/page"].map((link) => figma.prim[link.slice("@prim:".length)]);
const safe = (text) => text.replaceAll("&", "&amp;").replaceAll('"', "&quot;").replaceAll("<", "&lt;");

/** Puts the texts of one language and the drawn page into index.html. */
export function fill(html, page, app) {
  const alternates = page.alternates.map(([lang, url]) => `<link rel="alternate" hreflang="${lang}" href="${url}">`).join("\n");
  const values = { lang: page.lang, title: safe(page.title), description: safe(page.description), url: page.url, locale: page.locale, image: page.image, imagealt: safe(page.imagealt), alternates, app, light, dark };
  return html.replace(/<!--(\w+)-->/g, (all, key) => (key in values ? values[key] : all));
}
