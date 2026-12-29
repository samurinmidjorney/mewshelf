import { StrictMode } from "react";
import { renderToString } from "react-dom/server";
import { App } from "./App";
import { config } from "./config";
import { dicts, paths, type Lang } from "./i18n";

export const render = (lang: Lang) => renderToString(<StrictMode><App lang={lang} /></StrictMode>);

export function describe(lang: Lang) {
  const { extra } = dicts[lang], url = (l: Lang) => config.site + paths[l];
  const alternates: [string, string][] = [["en", url("en")], ["ru", url("ru")], ["x-default", url("en")]];
  const links = alternates.map(([l, u]) => `<xhtml:link rel="alternate" hreflang="${l}" href="${u}"/>`).join("");
  return {
    lang, title: extra.title, description: extra.description, url: url(lang), locale: lang === "ru" ? "ru_RU" : "en_US",
    image: `${config.site}/og-${lang}.png`, imagealt: extra.card, alternates,
    map: `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">${(["en", "ru"] as const).map((l) => `<url><loc>${url(l)}</loc>${links}</url>`).join("")}</urlset>\n`,
    robots: `User-agent: *\nAllow: /\nSitemap: ${config.site}/sitemap.xml\n`,
  };
}
