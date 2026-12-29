import type { ReactNode } from "react";
import { Cat } from "../cat/Cat";
import { config } from "../config";
import { useText } from "../i18n/Provider";
import { Icon } from "../ui/Icon";
import type { IconName } from "../ui/icons";
import { Button } from "../ui/parts";

function Way({ icon, title, text, children }: { icon: IconName; title: string; text: string; children?: ReactNode }) {
  return (
    <li className="way">
      <span className="badge is-48"><Icon name={icon} size={24} /></span>
      <span className="way-text"><span className="t-body-medium">{title}</span><span className="t-small soft">{text}</span></span>
      {children}
    </li>
  );
}

export function Download() {
  const { t } = useText();
  return (
    <section className="section download" id="download" aria-labelledby="get-title">
      <div className="download-left">
        <div className="download-text"><h2 className="t-display" id="get-title">{t("get/title")}</h2><p className="t-lead soft">{t("get/text")}</p></div>
        <Cat state="wait" follows="always" />
      </div>
      <ul className="ways">
        <Way icon="brand-apple" title="macOS" text={t("get/mac")}><Button href={config.download}>{t("nav/download")}</Button></Way>
        <Way icon="bookmark" title={t("get/extension")} text={t("get/extension-text")} />
        <Way icon="brand-github" title={t("hero/source")} text={t("get/source-text")}><Button look="secondary" href={config.repo}>{t("free/button")}</Button></Way>
      </ul>
    </section>
  );
}
