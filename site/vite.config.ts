import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";
import { fill } from "./scripts/page.mjs";

/** In development there is no prerendering: the page is filled with the texts of the asked language and drawn in the browser. */
const pages: Plugin = {
  name: "pages",
  apply: "serve",
  configureServer(server) {
    server.middlewares.use((request, _response, next) => {
      const path = (request.url ?? "").split("?")[0];
      if (path === "/ru" || path === "/ru/") { request.url = "/index.html?lang=ru"; }
      next();
    });
  },
  transformIndexHtml: { order: "pre", async handler(html, context) {
    const server = context.server;
    if (!server) return html;
    const lang = context.originalUrl?.startsWith("/ru") ? "ru" : "en";
    const { describe } = await server.ssrLoadModule("/src/entry-server.tsx");
    return fill(html, describe(lang), "");
  } },
};

export default defineConfig({
  plugins: [react(), pages],
  build: { target: "es2022", assetsInlineLimit: 0, cssCodeSplit: false, modulePreload: { polyfill: false } },
  server: { port: 5190, strictPort: true },
});
