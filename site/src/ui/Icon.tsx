import { icons, type IconName } from "./icons";

type Size = 12 | 16 | 20 | 24;
/** `accent` is one of the eight folder colors. */
export type Accent = "red" | "orange" | "yellow" | "green" | "teal" | "blue" | "purple" | "pink";

export function Icon({ name, size = 16, accent, isSoft = false }: { name: IconName; size?: Size; accent?: Accent; isSoft?: boolean }) {
  return (
    <svg viewBox="0 0 24 24" className={`icon is-${size}${isSoft ? " is-soft" : ""}`} data-accent={accent} aria-hidden="true">
      <path d={icons[name]} />
    </svg>
  );
}
