import { config } from "../config";
import { useText } from "../i18n/Provider";
import { Button } from "../ui/parts";

export function OpenSource() {
  const { t } = useText();
  return (
    <section className="section" aria-labelledby="free-title">
      <div className="card is-plate free">
        <div className="free-top">
          <div className="free-left"><p className="t-small soft">{t("free/label")}</p><h2 className="t-display" id="free-title">{t("free/title")}</h2></div>
          <div className="free-right"><p className="t-body soft">{t("free/text")}</p><Button look="plate" size="large" icon="brand-github" href={config.repo}>{t("free/button")}</Button></div>
        </div>
        <div className="facts">
          {([["$0", "free/1"], ["0", "free/2"], ["4", "free/3"]] as const).map(([number, key]) => <p className="fact" key={key}><span className="t-number">{number}</span><span className="t-body soft">{t(key)}</span></p>)}
        </div>
      </div>
    </section>
  );
}
