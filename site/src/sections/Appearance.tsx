import { AppWindow } from "../ui/AppWindow";
import { Section } from "../ui/parts";
import { CatRow } from "./CatRow";

export function Appearance() {
  return (
    <Section name="look">
      <div className="stack">
        <div className="grid is-halves">
          <div className="crop" data-theme="light"><AppWindow isWhole /></div>
          <div className="crop is-dark" data-theme="dark"><AppWindow isWhole /></div>
        </div>
        <CatRow />
      </div>
    </Section>
  );
}
