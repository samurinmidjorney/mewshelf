import type { ReactNode } from "react";
import { Cat } from "../cat/Cat";
import type { CatState } from "../cat/engine";
import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import { Item, Names, Picture, Section, type Site } from "../ui/parts";

const Question = ({ children }: { children: string }) => <p className="bubble t-body">{children}</p>;
function Answer({ text, cat, children }: { text: string; cat: CatState; children: ReactNode }) {
  return <div className="answer"><Cat state={cat} /><div className="answer-text"><p className="t-body">{text}</p>{children}</div></div>;
}
const Source = ({ picture, title, host }: { picture: Site; title: string; host: string }) => <span className="panel source"><Picture of={picture} className="is-80" /><Names small title={title} host={host} /></span>;

export function Ask() {
  const { t } = useText();
  return (
    <Section name="ask">
      <div className="grid is-wide-last">
        <div className="items"><Item of="ask/1" /><Item of="ask/2" /><Item of="ask/3" /><Item of="ask/4" /><Item of="ask/5" /></div>
        <div className="card chat" aria-hidden="true">
          <div className="messages">
            <Question>{t("chat/q1")}</Question>
            <Answer text={t("chat/a1")} cat="idle"><span className="sources"><Source picture="method" title="Method of Action" host="method.ac" /><Source picture="lawsofux" title="Laws of UX" host="lawsofux.com" /></span></Answer>
            <Question>{t("chat/q2")}</Question>
            <Answer text={t("chat/a2")} cat="wink">
              <span className="panel command"><Icon name="terminal-2" isSoft /><span className="t-small-medium grow">npm install @tabler/icons</span><span className="command-copy t-small-medium"><Icon name="copy" /><span>{t("chat/copy")}</span></span></span>
              <span className="with-icon t-small soft"><Icon name="world" />{t("chat/source")}</span>
            </Answer>
          </div>
          <div className="panel chat-input"><span className="t-body soft grow">{t("chat/input")}</span><Icon name="microphone" size={20} isSoft /><span className="send"><Icon name="arrow-up" size={20} /></span></div>
        </div>
      </div>
    </Section>
  );
}
