import type { ReactNode } from "react";
import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import { Item, Names, Picture, Section, type Site } from "../ui/parts";

const Free = () => <mark className="t-small-medium">free</mark>;
/** Words that have room only on a wide screen. */
const Wide = ({ children }: { children: ReactNode }) => <span className="wide-only">{children}</span>;

function Result({ picture, title, host, children }: { picture: Site; title: string; host: string; children: ReactNode }) {
  return <div className="result"><Picture of={picture} className="result-picture" /><Names title={title} host={host} /><p className="snippet t-small soft">{children}</p></div>;
}

export function Find() {
  const { t } = useText();
  return (
    <Section name="find">
      <div className="grid is-wide-first">
        <div className="card" aria-hidden="true">
          <div className="panel find-field"><Icon name="search" size={20} isSoft /><span className="t-lead grow">free<i className="caret" /></span><span className="t-small soft">{t("find/count")}</span></div>
          <div className="panel">
            <Result picture="method" title="Method of Action" host="method.ac">…<Wide>games to </Wide>help you learn design, for <Free />.</Result>
            <Result picture="gsap" title="GSAP" host="gsap.com">GSAP is now <Free /> for everyone<Wide>, thanks to Webflow’s support!</Wide></Result>
            <Result picture="tabler" title="Tabler Icons" host="tabler.io">Tabler Icons is <Free /> and open source<Wide>, and new icons keep coming.</Wide></Result>
          </div>
        </div>
        <div className="items is-even"><Item of="find/1" /><Item of="find/2" /><Item of="find/3" /></div>
      </div>
    </Section>
  );
}
