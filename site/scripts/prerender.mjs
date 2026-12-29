// After `vite build`: draws the page in both languages and writes it as ready HTML. The result needs no server code.
import { mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { gzipSync } from "node:zlib";
import { fill } from "./page.mjs";

const { render, describe } = await import("../.prerender/entry-server.js");
const template = await readFile("dist/index.html", "utf8");
// The letters arrive together with the page, so the words do not change their shape in front of the reader.
const fonts = (await readdir("dist/assets")).filter((name) => /Onest-(Regular|Medium).*\.woff$/.test(name)).map((name) => `<link rel="preload" href="/assets/${name}" as="font" type="font/woff" crossorigin>\n`).join("");
for (const [lang, file] of [["en", "dist/index.html"], ["ru", "dist/ru/index.html"]]) {
  const html = fill(template, describe(lang), render(lang)).replace("</head>", () => fonts + "</head>");
  if (/<!--\w+-->/.test(html.replace(/<!-- -->/g, ""))) throw new Error(`${file}: an empty place is left`);
  await mkdir(file.slice(0, file.lastIndexOf("/")), { recursive: true });
  await writeFile(file, html);
  console.log(`${file}  ${(html.length / 1024).toFixed(0)} KB, gzip ${(gzipSync(html).length / 1024).toFixed(0)} KB`);
}
const { map, robots } = describe("en");
await writeFile("dist/sitemap.xml", map);
await writeFile("dist/robots.txt", robots);
await rm(".prerender", { recursive: true, force: true });
