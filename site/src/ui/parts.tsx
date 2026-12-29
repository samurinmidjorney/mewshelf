import type { ReactNode } from "react";
import type { Key } from "../i18n";
import { useText } from "../i18n/Provider";
import { Icon } from "./Icon";
import type { IconName } from "./icons";

/** Sites on the pictures: real first screens, December 2026. */
export type Site = "cosmos" | "family" | "fontsinuse" | "gsap" | "ia" | "klim" | "lawsofux" | "linear" | "method" | "pangram" | "pentagram" | "rauno" | "raycast" | "stripe" | "tabler" | "te" | "typewolf";

/** The box comes from the style: the picture only fills it. */
export function Picture({ of, className, large = false, eager = false }: { of: Site; className: string; large?: boolean; eager?: boolean }) {
  return <img className={`picture ${className}`} src={`/pictures/${of}${large ? "-large" : ""}.webp`} alt="" loading={eager ? "eager" : "lazy"} decoding="async" />;
}

interface ButtonProps { href?: string; look?: "primary" | "secondary" | "plate"; size?: "large" | "medium"; icon?: IconName; children: ReactNode; className?: string }
/** With an address it is a link. Without one it is a drawing of a button inside a piece of the app. */
export function Button({ href, look = "primary", size = "medium", icon, children, className = "" }: ButtonProps) {
  const style = `button is-${look} is-${size} t-${size === "large" ? "body" : "small"}-medium ${className}`;
  const inside = <>{icon && <Icon name={icon} size={size === "large" ? 20 : 16} />}{children}</>;
  return href ? <a className={style} href={href}>{inside}</a> : <span className={style}>{inside}</span>;
}

export function Section({ id, name, children }: { id?: string; name: "save" | "find" | "ask" | "sort" | "models" | "keep" | "link" | "privacy" | "look"; children: ReactNode }) {
  const { t } = useText();
  return (
    <section className={`section ${name}`} id={id} aria-labelledby={`${name}-title`}>
      <div className="head">
        <span className="rule" />
        <div className="head-left">
          <p className="t-small soft">{t(`${name}/label`)}</p>
          <h2 className="t-title" id={`${name}-title`}>{t(`${name}/title`)}</h2>
        </div>
        <p className="head-text t-body soft">{t(`${name}/text`)}</p>
      </div>
      {children}
    </section>
  );
}

type Pair = Extract<Key, `${string}-title`> extends `${infer Name}-title` ? Name : never;

export function CardHead({ of }: { of: Pair }) {
  const { t } = useText();
  return (
    <div className="card-head">
      <h3 className="t-heading">{t(`${of}-title` as Key)}</h3>
      <p className="t-body muted">{t(`${of}-text` as Key)}</p>
    </div>
  );
}

export function Item({ of }: { of: Pair }) {
  const { t } = useText();
  return (
    <div className="item">
      <h3 className="t-body-medium">{t(`${of}-title` as Key)}</h3>
      <p className="t-small soft">{t(`${of}-text` as Key)}</p>
    </div>
  );
}

export function Chip({ look = "filled", icon, children }: { look?: "filled" | "dashed" | "outline"; icon?: ReactNode; children: ReactNode }) {
  return <span className={`chip is-${look} t-caption`}>{icon}{children}</span>;
}

/** Name over address, next to a picture. */
export function Names({ title, host, small = false, isLoose = false }: { title: string; host: string; small?: boolean; isLoose?: boolean }) {
  return (
    <span className={`names${isLoose ? " is-loose" : ""}`}>
      <span className={small ? "t-small-medium" : "t-body-medium"}>{title}</span>
      <span className={`soft ${small ? "t-caption" : "t-small"}`}>{host}</span>
    </span>
  );
}
