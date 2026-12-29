import { Cat } from "../cat/Cat";
import { config } from "../config";
import type { Key } from "../i18n";
import { useText } from "../i18n/Provider";
import { LanguageLink } from "../ui/LanguageLink";

export function Footer() {
  const { t, extra } = useText();
  const column = (title: Key, links: [string, string][]) => (
    <div className="footer-column"><p className="t-small soft">{t(title)}</p><ul>{links.map(([href, text]) => <li key={text}><a className="link t-small" href={href}>{text}</a></li>)}</ul></div>
  );
  return (
    <footer className="section footer">
      <div className="footer-top">
        <div className="footer-about"><p className="footer-name t-heading"><Cat />Mewshelf</p><p className="t-small soft">{t("foot/text")}</p></div>
        <nav className="footer-columns" aria-label={extra.links}>
          {column("foot/product", [["#features", t("nav/features")], ["#models", t("nav/models")], ["#privacy", t("nav/privacy")], ["#questions", t("nav/questions")]])}
          {column("foot/code", [[config.repo, t("hero/source")], [config.versions, t("foot/versions")], [config.licence, t("foot/licence")], [config.issue, t("foot/issue")]])}
          {column("foot/contact", [[config.mail, t("foot/write")], [config.repo, "GitHub"]])}
        </nav>
      </div>
      <div className="footer-bottom t-small soft"><p>{t("foot/author")}</p><p>{t("foot/icons")}</p><LanguageLink /></div>
    </footer>
  );
}
