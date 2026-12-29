import { paths } from "../i18n";
import { useText } from "../i18n/Provider";

/** Changes the language in place. Without JavaScript it is an ordinary link to the other page. */
export function LanguageLink({ className = "" }: { className?: string }) {
  const { lang, t, speak } = useText(), other = lang === "en" ? "ru" : "en";
  return (
    <a className={`link t-small soft ${className}`} href={paths[other]} hrefLang={other} lang={other} onClick={(event) => {
      if (event.metaKey || event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      speak(other, event.currentTarget);
    }}>{t("nav/language")}</a>
  );
}
