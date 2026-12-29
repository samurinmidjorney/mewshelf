import { useText } from "../i18n/Provider";
import { Lights } from "../ui/AppWindow";
import { Icon, type Accent } from "../ui/Icon";
import type { IconName } from "../ui/icons";
import { Button, CardHead, Chip, Item, Names, Picture, Section } from "../ui/parts";

const browsers: IconName[] = ["brand-chrome", "brand-edge", "brand-arc", "brand-opera", "brand-vivaldi", "brand-safari", "brand-firefox"];

function Folder({ icon, accent, parent, name, isSelected = false }: { icon: IconName; accent?: Accent; parent?: string; name: string; isSelected?: boolean }) {
  return (
    <span className={`folder-row${isSelected ? " is-selected" : ""}`}>
      <Icon name={icon} accent={accent} isSoft={!accent} />
      <span className="t-small grow">{parent && <span className="soft">{parent} › </span>}{name}</span>
      {isSelected && <Icon name="check" />}
    </span>
  );
}

function Kind({ icon, children }: { icon: IconName; children: string }) {
  return <span className="kind"><Icon name={icon} isSoft /><span className="t-small grow">{children}</span><Icon name="check" accent="green" /></span>;
}

export function Save() {
  const { t } = useText();
  return (
    <Section id="features" name="save">
      <div className="save-body">
        <div className="grid is-wide-first">
          <article className="card browsers">
            <div className="browsers-head"><CardHead of="save/browsers" /><span className="browser-icons">{browsers.map((name) => <Icon key={name} name={name} size={20} />)}</span></div>
            <div className="browser" aria-hidden="true">
              <div className="browser-bar"><Lights /><span className="address t-caption soft"><Icon name="lock" size={12} />method.ac</span><span className="extension"><Icon name="bookmark" /></span></div>
              <div className="browser-page">
                <Picture of="method" large className="browser-picture" />
                <div className="popup">
                  <span className="popup-page"><Picture of="method" className="is-64" /><Names small title="Method of Action" host="method.ac" /></span>
                  <span className="search t-small soft"><Icon name="search" />{t("popup/find")}</span>
                  <span className="popup-folders">
                    <Folder icon="palette" accent="pink" parent={t("app/design")} name={t("app/websites")} isSelected />
                    <Folder icon="typography" accent="pink" name={t("app/type")} />
                    <Folder icon="tool" accent="teal" name={t("app/tools")} />
                    <Folder icon="plus" name={t("popup/new")} />
                  </span>
                  <span className="actions"><Button look="secondary">{t("popup/cancel")}</Button><Button>{t("popup/save")}</Button></span>
                </div>
              </div>
            </div>
          </article>
          <article className="card copy">
            <CardHead of="save/copy" />
            <div className="panel copy-page" aria-hidden="true">
              <Picture of="ia" large className="copy-picture" />
              <Kind icon="photo">{t("save/copy-picture")}</Kind><Kind icon="file-text">{t("save/copy-words")}</Kind><Kind icon="file">PDF</Kind>
            </div>
          </article>
        </div>
        <div className="grid is-halves save-more">
          <div className="more">
            <Item of="save/any" />
            <div className="more-box" aria-hidden="true">
              <Names small isLoose title={t("save/any-quote")} host="ia.net" />
              <Folder icon="typography" accent="pink" parent={t("app/design")} name={t("app/type")} isSelected />
              <span className="actions"><Button look="secondary">{t("popup/cancel")}</Button><Button>{t("popup/save")}</Button></span>
            </div>
          </div>
          <div className="more">
            <Item of="save/import" />
            <div className="more-box" aria-hidden="true">
              <span className="chips">{["Chrome", "Safari", "X", "Raindrop", "Pocket", "HTML", "CSV", "JSON"].map((name) => <Chip key={name} look="outline">{name}</Chip>)}</span>
              <span className="import-result with-icon t-small-medium"><Icon name="circle-check" accent="green" />{t("save/import-result")}</span>
            </div>
          </div>
        </div>
      </div>
    </Section>
  );
}
