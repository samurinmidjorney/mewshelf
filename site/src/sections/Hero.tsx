import { config } from "../config";
import { useText } from "../i18n/Provider";
import { AppWindow } from "../ui/AppWindow";
import { Button } from "../ui/parts";

export function Hero() {
  const { t } = useText();
  return (
    <section className="section hero" id="top" aria-labelledby="hero-title">
      <div className="hero-intro">
        <p className="eyebrow"><span className="t-overline">Mewshelf</span><span className="t-small soft">{t("hero/eyebrow")}</span></p>
        <h1 className="t-display" id="hero-title">{t("hero/title")}</h1>
        <div className="hero-actions">
          <div className="buttons">
            <Button size="large" icon="download" href={config.download}>{t("hero/download")}</Button>
            <Button size="large" look="secondary" icon="brand-github" href={config.repo}>{t("hero/source")}</Button>
          </div>
          <p className="t-small soft">{t("hero/note")}</p>
        </div>
        <div className="hero-lead"><p className="t-lead-medium">{t("hero/lead")}</p><p className="t-lead soft">{t("hero/text")}</p></div>
      </div>
      <AppWindow eager />
    </section>
  );
}
