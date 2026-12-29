import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import { CardHead, Names, Picture, Section, type Site } from "../ui/parts";

export function EveryDay() {
  const { t } = useText();
  const forgotten: [Site, string, string][] = [["rauno", "Rauno Freiberg", "rauno.me"], ["klim", "Klim Type Foundry", "klim.co.nz"], ["cosmos", "Cosmos", "cosmos.so"]];
  return (
    <Section name="keep">
      <div className="stack">
        <div className="grid is-wide-last">
          <article className="card is-spread reminders">
            <CardHead of="keep/1" />
            <div className="panel times" aria-hidden="true">
              {([["keep/1-a", "19:00"], ["keep/1-b", "9:00"], ["keep/1-c", "9:00"]] as const).map(([key, time], i) => <span key={key} className={`time t-small${i === 1 ? " is-selected" : ""}`}>{t(key)}<span className="soft">{time}</span></span>)}
            </div>
          </article>
          <article className="card is-spread forgotten">
            <CardHead of="keep/2" />
            <div className="forgotten-row" aria-hidden="true">
              {forgotten.map(([picture, title, host]) => (
                <div className="panel forgotten-page" key={host}>
                  <Picture of={picture} className="forgotten-picture" /><Names small title={title} host={host} />
                  <span className="forgotten-buttons t-caption-medium"><span className="small-button">{t("keep/2-keep")}</span><span className="small-button">{t("keep/2-open")}</span></span>
                </div>
              ))}
            </div>
          </article>
        </div>
        <article className="card broken">
          <CardHead of="keep/3" />
          <div className="panel broken-panel" aria-hidden="true">
            <Picture of="te" className="result-picture" />
            <span className="broken-status with-icon t-small-medium"><Icon name="link-off" accent="red" />{t("keep/3-status")}</span>
            <span className="chips t-caption-medium"><span className="small-button is-primary">{t("keep/3-copy")}</span><span className="small-button">{t("keep/3-archive")}</span></span>
          </div>
        </article>
      </div>
    </Section>
  );
}
