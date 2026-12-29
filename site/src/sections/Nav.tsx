import { useEffect, useState } from "react";
import { Cat } from "../cat/Cat";
import { config } from "../config";
import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import { LanguageLink } from "../ui/LanguageLink";
import { Button } from "../ui/parts";

const places = ["features", "models", "privacy", "questions"] as const;

/** The part of the page that is being read. */
function usePlace() {
  const [place, setPlace] = useState<(typeof places)[number]>("features");
  useEffect(() => {
    let frame = 0;
    const look = () => { frame = 0; setPlace(places.findLast((id) => (document.getElementById(id)?.getBoundingClientRect().top ?? 1) < innerHeight / 3) ?? "features"); };
    const plan = () => { frame ||= requestAnimationFrame(look); };
    look();
    addEventListener("scroll", plan, { passive: true });
    return () => { removeEventListener("scroll", plan); cancelAnimationFrame(frame); };
  }, []);
  return place;
}

export function Nav() {
  const { t, extra } = useText(), place = usePlace(), [isOpen, setOpen] = useState(false);
  useEffect(() => {
    document.documentElement.classList.toggle("has-menu", isOpen);
    if (!isOpen) return;
    const wide = matchMedia("(min-width: 1100px)"), close = () => setOpen(false), key = (event: KeyboardEvent) => { if (event.key === "Escape") close(); };
    wide.addEventListener("change", close); addEventListener("keydown", key);
    return () => { wide.removeEventListener("change", close); removeEventListener("keydown", key); };
  }, [isOpen]);
  return (
    <header className="nav">
      <a className="logo t-body-medium" href="#top" aria-label={extra.home} onClick={() => setOpen(false)}><Cat follows="always" />Mewshelf</a>
      <nav className="nav-links" aria-label={extra.sections}>
        {places.map((id) => <a key={id} className={place === id ? "link t-small-medium" : "link t-small soft"} href={`#${id}`} aria-current={place === id ? "true" : undefined}>{t(`nav/${id}`)}</a>)}
      </nav>
      <div className="nav-right">
        <LanguageLink />
        <a className="link t-small soft nav-github" href={config.repo}>GitHub</a>
        <Button look="secondary" href={config.download} className="nav-download">{t("nav/download")}</Button>
        <button type="button" className="nav-menu" aria-expanded={isOpen} aria-controls="menu" aria-label={isOpen ? extra.closeMenu : extra.openMenu} onClick={() => setOpen(!isOpen)}><Icon name={isOpen ? "x" : "menu-2"} size={24} /></button>
      </div>
      <div className="menu" id="menu" hidden={!isOpen}>
        <nav className="menu-links" aria-label={extra.sections}>
          {places.map((id) => <a key={id} className="t-heading" href={`#${id}`} onClick={() => setOpen(false)}>{t(`nav/${id}`)}</a>)}
        </nav>
        <div className="buttons">
          <Button size="large" icon="download" href={config.download}>{t("hero/download")}</Button>
          <Button size="large" look="secondary" icon="brand-github" href={config.repo}>{t("hero/source")}</Button>
        </div>
      </div>
    </header>
  );
}
