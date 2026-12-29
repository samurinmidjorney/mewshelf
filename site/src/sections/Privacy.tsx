import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import { Button, CardHead, Item, Section } from "../ui/parts";

export function Privacy() {
  const { t } = useText();
  return (
    <Section id="privacy" name="privacy">
      <div className="grid is-halves">
        <article className="card is-spread locked">
          <CardHead of="privacy/lock" />
          <div className="panel unlock" aria-hidden="true">
            <span className="unlock-name t-body-medium"><span className="badge is-40"><Icon name="lock" size={20} /></span>{t("privacy/lock-name")}</span>
            <span className="unlock-password"><span className="password">{Array.from({ length: 6 }, (_, i) => <i className="dot" key={i} />)}<Icon name="eye" isSoft /></span><span className="t-small is-error">{t("privacy/lock-error")}</span></span>
            <span className="actions"><Button>{t("privacy/lock-open")}</Button></span>
          </div>
        </article>
        <div className="items is-even"><Item of="privacy/1" /><Item of="privacy/2" /><Item of="privacy/3" /><Item of="privacy/4" /></div>
      </div>
    </Section>
  );
}
