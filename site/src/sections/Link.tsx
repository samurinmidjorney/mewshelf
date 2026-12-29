import type { ReactNode } from "react";
import { Cat } from "../cat/Cat";
import type { Key } from "../i18n";
import { useText } from "../i18n/Provider";
import { Icon, type Accent } from "../ui/Icon";
import type { IconName } from "../ui/icons";
import { CardHead, Section } from "../ui/parts";

const folders: [IconName, Accent, Key][] = [["palette", "pink", "app/design"], ["tool", "teal", "app/tools"], ["typography", "pink", "app/type"]];
const calls = [["search_bookmarks", "Claude Code"], ["get_bookmark", "Claude Code"], ["add_bookmark", "Codex"], ["save_smart_folder", "Codex"]];

export function Link() {
  const { t } = useText();
  const library = (name: string, icon: ReactNode, isPlain: boolean) => (
    <div className="panel library">
      <span className="library-row t-small-medium">{icon}{name}</span>
      {folders.map(([own, accent, key]) => <span className="library-row t-small" key={key}><Icon name={isPlain ? "folder" : own} accent={isPlain ? undefined : accent} isSoft={isPlain} />{t(key)}</span>)}
    </div>
  );
  return (
    <Section name="link">
      <div className="grid is-halves">
        <article className="card is-spread">
          <CardHead of="link/1" />
          <div className="pair" aria-hidden="true">{library("Chrome", <Icon name="brand-chrome" />, true)}<Icon name="arrows-left-right" size={20} isSoft />{library("Mewshelf", <Cat />, false)}</div>
        </article>
        <article className="card is-spread is-plate">
          <CardHead of="link/2" />
          <div className="calls" aria-hidden="true">
            <span className="call-access t-small soft">{t("link/agents")}<span className="with-icon is-tight t-small-medium">{t("link/access")}<Icon name="chevron-down" isSoft /></span></span>
            {calls.map(([tool, agent]) => <span className="call" key={tool}><Icon name="check" isSoft /><span className="t-small-medium grow">{tool}</span><span className="t-small soft">{agent}</span></span>)}
          </div>
        </article>
      </div>
    </Section>
  );
}
