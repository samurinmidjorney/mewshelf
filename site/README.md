# mewshelf.com

The page of the app: English at `/`, Russian at `/ru/`. The layout, the colors, the sizes and the words come from the Figma file «Mewshelf», collection Landing.

```
npm install
npm run dev      # http://localhost:5190
npm run build    # dist/: two finished pages, any static host will do
npm run check    # language, theme, widths, cats, links: needs a build
npm run cards    # pictures for links in messengers, then build again
```

- `design/figma.json` is the export of the Figma variables. `npm run tokens` makes `src/styles/tokens.css` and the words in `src/i18n/*.json` from it. Do not edit those by hand.
- `src/styles/index.css` uses only tokens, `npm run check` looks after that.
- The theme follows the system. `?theme=dark` and `?theme=light` show the other one.
- `src/cat/engine.ts` is the cat of the app, the same motion as in `App/Core/MascotMotion.swift`. Every cat of the color row has a scene of its own.
- `src/cat/glass.ts` is the surprise of that row: when all nine cats have one color, the page breaks like glass.
- The site is published from the branch `gh-pages`: it holds the contents of `dist/` and nothing else.
- The font is Onest, SIL Open Font License. Icons are Tabler, MIT.
