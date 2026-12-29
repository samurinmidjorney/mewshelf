/** The addresses the page leads to. They live here and nowhere else. */
const repo = "https://github.com/samurinmidjorney/mewshelf";

export const config = {
  site: "https://mewshelf.com",
  repo,
  download: `${repo}/releases/latest`,
  versions: `${repo}/releases`,
  licence: `${repo}/blob/main/LICENSE`,
  issue: `${repo}/issues`,
  mail: "mailto:polka@samurin.anonaddy.me",
} as const;
