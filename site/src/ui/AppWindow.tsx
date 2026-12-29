import { Cat } from "../cat/Cat";
import type { Key } from "../i18n";
import { useText } from "../i18n/Provider";
import { Icon, type Accent } from "./Icon";
import type { IconName } from "./icons";
import { Chip, Picture, type Site } from "./parts";

type Row = [icon: IconName, name: Key, count: string, accent?: Accent, isInside?: boolean];
const main: Row[] = [["bookmark", "app/all", "412"], ["inbox", "app/none", "18"], ["sparkles", "app/review", "3"], ["message-circle", "app/ask", ""]];
const folders: Row[] = [["palette", "app/design", "164", "pink"], ["typography", "app/type", "48", "pink", true], ["tool", "app/tools", "52", "teal"], ["code", "app/code", "97", "blue"], ["train", "app/travel", "31", "orange"], ["home", "app/home", "26", "green"], ["folder-search", "app/month", "12", "purple"]];
const tags: Row[] = [["hash", "tag/landing", "54"], ["hash", "tag/type", "48"], ["hash", "tag/studio", "22"], ["hash", "tag/tools", "19"]];

const cards: [title: string, host: string, picture: Site, folder: Accent, tags: [Key, Key]][] = [
  ["Pentagram", "pentagram.com", "pentagram", "pink", ["tag/studio", "tag/identity"]], ["Raycast", "raycast.com", "raycast", "teal", ["tag/tools", "tag/launcher"]], ["Family", "family.co", "family", "pink", ["tag/illustration", "tag/landing"]],
  ["Stripe", "stripe.com", "stripe", "pink", ["tag/landing", "tag/color"]], ["Fonts In Use", "fontsinuse.com", "fontsinuse", "pink", ["tag/type", "tag/archive"]], ["Linear", "linear.app", "linear", "teal", ["tag/tools", "tag/product"]],
  ["Cosmos", "cosmos.so", "cosmos", "pink", ["tag/landing", "tag/archive"]], ["Typewolf", "typewolf.com", "typewolf", "pink", ["tag/type", "tag/archive"]], ["Pangram Pangram", "pangrampangram.com", "pangram", "pink", ["tag/type", "tag/studio"]],
];

export const Lights = () => <span className="lights"><i data-light="close" /><i data-light="minimize" /><i data-light="zoom" /></span>;

export function SideRow({ row: [icon, name, count, accent, isInside], isSelected = false }: { row: Row; isSelected?: boolean }) {
  const { t } = useText();
  return (
    <span className={`side-row${isSelected ? " is-selected" : ""}${isInside ? " is-inside" : ""}`}>
      <Icon name={icon} accent={accent} isSoft={icon === "hash"} /><span className="t-small grow">{t(name)}</span><span className="t-caption soft">{count}</span>
    </span>
  );
}

function Group({ name, count, rows }: { name: Key; count: number; rows: Row[] }) {
  const { t } = useText();
  return (
    <div className="side-group">
      <span className="side-title t-caption soft">{t(name)} <span>{count}</span><Icon name="chevron-down" size={12} /></span>
      {rows.map((row) => <SideRow key={row[1]} row={row} />)}
    </div>
  );
}

/** A drawing of the app. `isWhole` keeps the desktop form on a phone too: there it is shown through a small opening. */
export function AppWindow({ isWhole = false, eager = false }: { isWhole?: boolean; eager?: boolean }) {
  const { t } = useText();
  return (
    <div className={`window${isWhole ? " is-whole" : ""}`} aria-hidden="true">
      <div className="window-side">
        <div className="window-top"><Lights /><span className="window-cat"><Cat state="curious" /></span></div>
        <div className="side-group">{main.map((row, i) => <SideRow key={row[1]} row={row} isSelected={i === 0} />)}</div>
        <Group name="app/folders" count={7} rows={folders} />
        <Group name="app/tags" count={15} rows={tags} />
      </div>
      <div className="window-pane">
        <div className="tools">
          <span className="search t-small soft"><Icon name="search" />{t("app/search")}</span>
          <span className="tool"><Icon name="arrows-sort" /></span><span className="tool is-selected"><Icon name="layout-grid" /></span>
          <span className="tool"><Icon name="list" /></span><span className="tool"><Icon name="layout-sidebar-right" /></span>
          <span className="add t-small-medium"><Icon name="plus" />{t("app/add")}</span>
        </div>
        <div className="pane-title">
          <span className="pane-name t-heading">{t("app/all-title")}<span className="soft">412</span></span>
          <span className="organize t-small-medium"><Icon name="sparkles" /><span>{t("app/organize")}</span></span>
        </div>
        <div className="bookmarks">
          {cards.map(([title, host, picture, folder, [a, b]]) => (
            <div className="bookmark" key={host}>
              <Picture of={picture} className="bookmark-picture" eager={eager} />
              <div className="bookmark-text">
                <span className="t-small-medium">{title}</span>
                <span className="host t-caption soft"><i className="dot" data-accent={folder} />{host}</span>
                <span className="bookmark-tags"><Chip>{t(a)}</Chip><Chip>{t(b)}</Chip></span>
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
