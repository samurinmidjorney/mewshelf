import { useText } from "../i18n/Provider";

export function Questions() {
  const { t } = useText();
  return (
    <section className="section questions" id="questions" aria-labelledby="faq-title">
      <div className="head-left"><p className="t-small soft">{t("faq/label")}</p><h2 className="t-title" id="faq-title">{t("faq/title")}</h2></div>
      <dl>
        {([1, 2, 3, 4] as const).map((n) => <div className="question" key={n}><dt className="t-body-medium">{t(`faq/${n}-title`)}</dt><dd className="t-body soft">{t(`faq/${n}-text`)}</dd></div>)}
      </dl>
    </section>
  );
}
