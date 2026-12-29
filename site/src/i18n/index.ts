import en from "./en.json";
import ru from "./ru.json";
import { extra } from "./extra";

export type Lang = "en" | "ru";
export type Key = keyof typeof en;

/** Short words never stay alone at the end of a line. */
const tidy = (text: string) => text.replace(/(?<=^|[\s(«])([а-яё]{1,2})[ ]+(?=\S)/giu, "$1\u00a0");
const texts: Record<Lang, Record<Key, string>> = { en, ru: Object.fromEntries(Object.entries(ru).map(([key, value]) => [key, tidy(value)])) as typeof ru };

export const dicts = {
  en: { t: (key: Key) => texts.en[key], extra: extra.en },
  ru: { t: (key: Key) => texts.ru[key], extra: extra.ru },
};
export const paths: Record<Lang, string> = { en: "/", ru: "/ru/" };
export const langOf = (path: string): Lang => (/^\/ru(\/|$)/.test(path) ? "ru" : "en");
