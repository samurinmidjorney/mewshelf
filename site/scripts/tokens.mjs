// Turns the export of the Figma variables (design/figma.json) into CSS variables and texts.
// Nothing here has a value of its own: a color, a gap or a word is changed in Figma, exported and built again.
import { readFile, writeFile } from "node:fs/promises";

const figma = JSON.parse(await readFile("design/figma.json", "utf8"));
const css = (...path) => "--" + path.join("/").replace(/[/_ ]/g, "-").toLowerCase();
const groups = { prim: "", app: "app/", theme: "", site: "site/" };
const name = (group, key) => css(groups[group] + key);

/** Lengths get px, letters rem: they follow the font size chosen in the browser. */
function unit(key, value) {
  if (typeof value !== "number") return key === "font/onest" ? `"${value}"` : value;
  if (/weight|\/400$|\/500$|\/600$/.test(key) && key.startsWith("type/weight")) return String(value);
  return key.startsWith("number/") || value === 0 ? String(value) : `${value}px`;
}
/** Follows aliases down to a primitive number, so one number can be a length, a weight or a letter size. */
const deep = (value, mode) => {
  while (typeof value === "string" && value[0] === "@") {
    const [group, key] = split(value), next = figma[group][key];
    value = Array.isArray(next) ? next[mode] : next;
  }
  return value;
};
const split = (alias) => { const at = alias.indexOf(":"); return [alias.slice(1, at), alias.slice(at + 1)]; };
const link = (value) => (typeof value === "string" && value[0] === "@" ? `var(${name(...split(value))})` : value);

function site(key, value, mode) {
  const end = deep(value, mode);
  if (typeof end !== "number") return key === "type/family" ? `"${end}", system-ui, sans-serif` : link(value);
  if (key.startsWith("type/weight")) return link(value);
  const measure = key.startsWith("type/") ? `${1 / 16}rem` : "1px";
  return typeof value === "string" ? `calc(${link(value)} * ${measure})` : `calc(${value} * ${measure})`;
}

const both = (group, mode) => Object.entries(figma[group]).map(([key, value]) => [key, Array.isArray(value) ? value[mode] : value, Array.isArray(value)]);
const lines = (list) => list.map(([key, value]) => `  ${key}: ${value};`).join("\n");
const block = (selector, list, pad = "") => `${selector} {\n${lines(list)}\n}`.replace(/^/gm, pad);

const primitives = [...both("prim", 0).map(([key, value]) => [name("prim", key), unit(key, value)]), ...both("app", 0).map(([key, value]) => [name("app", key), value])];
const theme = (mode) => [["color-scheme", mode ? "dark" : "light"], ...both("theme", mode).map(([key, value]) => [name("theme", key), link(value)])].map(([key, value]) => [key.replace("--color-scheme", "color-scheme"), value]);
const isColor = (key) => key.startsWith("color/") || key.endsWith("-color");
const colors = both("site", 0).filter(([key]) => isColor(key)).map(([key, value]) => [name("site", key), link(value)]);
const shadows = figma.fx.map(([title, layers]) => [css("site/shadow", title), layers.map((layer) => [layer.offsetX, layer.offsetY, layer.radius, layer.spread].map((key) => (key ? `var(${name("site", key)})` : "0")).join(" ") + ` var(${name("site", layer.color)})`).join(", ")]);
const measures = (mode, onlyDifferent) => both("site", mode).filter(([key, , differs]) => !isColor(key) && (!onlyDifferent || differs)).map(([key, value]) => [name("site", key), site(key, value, mode)]);

const styles = figma.ts.map(([title, tokens, , , , , letters]) => {
  const use = (field) => `var(${name("site", tokens[field])})`;
  return `.t-${title.toLowerCase().replaceAll(" ", "-")} { font: ${use("fontWeight")} ${use("fontSize")}/${use("lineHeight")} ${use("fontFamily")}; letter-spacing: ${use("letterSpacing")};${letters === "UPPER" ? " text-transform: uppercase;" : ""} }`;
});

await writeFile("src/styles/tokens.css", `/* Made by scripts/tokens.mjs from design/figma.json. Do not edit by hand. */

/* Primitives */
${block(":root", primitives)}

/* Theme: collection Landing. It follows the system, data-theme fixes it for a part of the page. */
${block(":root, [data-theme=light]", theme(0))}
@media (prefers-color-scheme: dark) {
${block(":root:not([data-theme])", theme(1), "  ")}
}
${block("[data-theme=dark]", theme(1))}

/* Roles: collection Site. Repeated in every fixed theme, so the roles are counted from its colors. */
${block(":root, [data-theme]", [...colors, ...shadows])}
${block(":root", measures(0))}
@media (max-width: 1099px) {
${block(":root", measures(1, true), "  ")}
}

/* Text styles */
${styles.join("\n")}
`);

for (const [mode, lang] of ["en", "ru"].entries()) {
  await writeFile(`src/i18n/${lang}.json`, JSON.stringify(Object.fromEntries(Object.entries(figma.text).map(([key, value]) => [key, value[mode]])), null, 2) + "\n");
}
console.log(`tokens: ${primitives.length} primitives, ${Object.keys(figma.theme).length} theme colors, ${Object.keys(figma.site).length} roles, ${Object.keys(figma.text).length} texts`);
