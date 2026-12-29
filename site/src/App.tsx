import { LanguageProvider } from "./i18n/Provider";
import type { Lang } from "./i18n";
import { Appearance } from "./sections/Appearance";
import { Ask } from "./sections/Ask";
import { Download } from "./sections/Download";
import { EveryDay } from "./sections/EveryDay";
import { Find } from "./sections/Find";
import { Footer } from "./sections/Footer";
import { Hero } from "./sections/Hero";
import { Link } from "./sections/Link";
import { Models } from "./sections/Models";
import { Nav } from "./sections/Nav";
import { OpenSource } from "./sections/OpenSource";
import { Organize } from "./sections/Organize";
import { Privacy } from "./sections/Privacy";
import { Questions } from "./sections/Questions";
import { Save } from "./sections/Save";

export function App({ lang }: { lang: Lang }) {
  return (
    <LanguageProvider start={lang}>
      <Nav />
      <main>
        <Hero />
        <Save />
        <Find />
        <Ask />
        <Organize />
        <Models />
        <EveryDay />
        <Link />
        <Privacy />
        <Appearance />
        <OpenSource />
        <Questions />
        <Download />
      </main>
      <Footer />
    </LanguageProvider>
  );
}
