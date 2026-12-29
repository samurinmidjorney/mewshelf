import { useText } from "../i18n/Provider";
import { Section } from "../ui/parts";

export function Models() {
  const { t } = useText();
  const columns = [["Ollama", "LM Studio"], ["Codex CLI", "Antigravity CLI"], ["Claude", "OpenAI", "Gemini", "DeepSeek", "OpenRouter", "OpenCode"], t("models/4-names").split("\n")];
  return (
    <Section id="models" name="models">
      <div className="columns">
        {columns.map((names, i) => {
          const n = (i + 1) as 1 | 2 | 3 | 4;
          return (
            <article className="column" key={n}>
              <h3 className="t-small soft">{t(`models/${n}-title`)}</h3>
              <ul className="t-heading">{names.map((name) => <li key={name}>{name}</li>)}</ul>
              <p className="t-small soft">{t(`models/${n}-text`)}</p>
            </article>
          );
        })}
      </div>
    </Section>
  );
}
