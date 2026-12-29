import { existsSync, readFileSync } from "node:fs";
import { createServer } from "node:http";
import { extname } from "node:path";

const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff": "font/woff" };

/** Serves dist/ at a free local address, as a static host would. */
export async function serve() {
  if (!existsSync("dist/ru/index.html")) throw new Error("Run npm run build first");
  const server = createServer((request, response) => {
    let path = new URL(request.url, "http://x").pathname;
    if (path.endsWith("/")) path += "index.html";
    if (path.includes("..") || !existsSync(`dist${path}`)) { response.writeHead(404).end(); return; }
    response.writeHead(200, { "content-type": types[extname(path)] ?? "text/plain" }).end(readFileSync(`dist${path}`));
  }).listen(0, "127.0.0.1");
  await new Promise((done) => server.once("listening", done));
  return { base: `http://127.0.0.1:${server.address().port}`, close: () => server.close() };
}
