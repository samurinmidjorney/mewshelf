import type { ReactNode } from "react";
import type { Key } from "../i18n";
import { useText } from "../i18n/Provider";
import { SideRow } from "../ui/AppWindow";
import { Icon, type Accent } from "../ui/Icon";
import type { IconName } from "../ui/icons";
import { Button, CardHead, Chip, Names, Picture, Section } from "../ui/parts";

const icons: [IconName, Accent][] = [["palette", "pink"], ["code", "blue"], ["train", "orange"], ["home", "green"], ["tool", "teal"], ["tools-kitchen-2", "red"], ["camera", "purple"], ["plane", "blue"], ["movie", "red"], ["users", "orange"], ["server", "teal"], ["key", "yellow"], ["bell", "pink"], ["moon", "purple"], ["sun", "yellow"], ["cloud", "blue"], ["archive", "green"], ["device-laptop", "teal"], ["calendar", "red"], ["note", "orange"]];

export function Organize() {
  const { t } = useText();
  const rule = (key: Key) => <span className="rule-row t-small">{t(key)}<Icon name="chevron-down" isSoft /></span>;
  const tag = (chip: ReactNode, count: string) => <span className="tag-row">{chip}<span className="t-small soft">{count}</span></span>;
  return (
    <Section name="sort">
      <div className="stack">
        <div className="grid is-halves">
          <article className="card suggestion">
            <CardHead of="sort/1" />
            <div className="panel suggestion-panel" aria-hidden="true">
              <span className="suggestion-page"><Picture of="raycast" className="result-picture" /><span className="names is-loose"><span className="t-body-medium">Raycast</span><span className="t-small soft">{t("sort/summary")}</span></span></span>
              <span className="model">
                <span className="with-icon t-small soft"><Icon name="sparkles" />{t("sort/hint")}</span>
                <span className="chips"><Chip look="dashed" icon={<Icon name="tool" accent="teal" />}>{t("app/tools")}</Chip><Chip look="dashed">{t("tag/product")}</Chip><Chip look="dashed">{t("tag/launcher")}</Chip></span>
              </span>
              <span className="actions"><Button look="secondary">{t("sort/decline")}</Button><Button>{t("sort/accept")}</Button></span>
            </div>
            <div className="panel suggestion-next" aria-hidden="true"><Picture of="ia" className="result-picture" /><Names isLoose title="iA" host="ia.net" /></div>
          </article>
          <article className="card">
            <CardHead of="sort/2" />
            <div className="panel tree" aria-hidden="true">
              <SideRow row={["palette", "app/design", "164", "pink"]} /><SideRow row={["typography", "app/type", "48", "pink", true]} isSelected /><SideRow row={["world", "app/websites", "31", "pink", true]} />
              <SideRow row={["tool", "app/tools", "52", "teal"]} /><SideRow row={["code", "app/code", "97", "blue"]} /><SideRow row={["train", "app/travel", "31", "orange"]} /><SideRow row={["home", "app/home", "26", "green"]} /><SideRow row={["folder-search", "app/month", "12", "purple"]} />
            </div>
          </article>
        </div>
        <div className="grid is-thirds">
          <article className="card is-spread">
            <CardHead of="sort/3" />
            <div className="panel rules" aria-hidden="true">{rule("sort/rule-1")}{rule("sort/rule-2")}{rule("sort/rule-3")}<span className="rules-count t-small-medium">{t("sort/rule-count")}</span></div>
          </article>
          <article className="card is-spread">
            <CardHead of="sort/4" />
            <div className="panel merge" aria-hidden="true">
              {tag(<Chip>{t("tag/type")}</Chip>, "48")}{tag(<Chip>{t("tag/types")}</Chip>, "6")}{tag(<Chip look="outline">{t("tag/type")}</Chip>, "54")}
              <span className="actions"><Button>{t("sort/merge")}</Button></span>
            </div>
          </article>
          <article className="card is-spread">
            <CardHead of="sort/5" />
            <div className="panel icon-grid" aria-hidden="true">{icons.map(([name, accent]) => <Icon key={name} name={name} accent={accent} size={24} />)}</div>
          </article>
        </div>
      </div>
    </Section>
  );
}
