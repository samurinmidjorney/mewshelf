# Privacy

*28 December 2026. This page covers the browser extension “Save to Mewshelf” and the Mewshelf app for Mac.*

There is no account, no analytics, no advertising and no server of ours. We never receive your data, so we cannot read, sell or share it.

## The browser extension

The extension talks to one place: the Mewshelf app on the same Mac, at the address `127.0.0.1`. What you save never goes over the internet. The card also shows the small icon of the site you are on, which the browser loads from that site as usual.

| What | When it is read | Where it goes |
|---|---|---|
| Address, title, icon address, text and a screenshot of the open page | Only when you click the cat, use its shortcut or choose Mewshelf in the right-click menu | To the Mewshelf app when you press **Save**. If you close the card, the page is forgotten |
| Text you selected, or the address of a link | Only when you choose to save it | To the Mewshelf app |
| The list of your browser bookmarks: names, addresses, folders and dates | Only if you turn on **Keep bookmarks in sync** in the settings of Mewshelf. It is off by default | To the Mewshelf app |

To offer you folders and to tell whether a page is already saved, the extension asks the app for the names of your folders and sends it the address of the page the card is open on.

The extension remembers three small things in the browser: a random number that tells one browser profile from another, whether it has met the Mewshelf app, and its last version. Once a minute it asks the app whether syncing is on. It does not follow which pages you visit. It loads no code from the internet.

**Download** in the card opens the page of Mewshelf on GitHub. GitHub has its own [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

## The Mewshelf app

- Bookmarks, screenshots, texts and copies are kept on your Mac, in `~/Library/Application Support/Mewshelf`.
- The app goes online to open the pages you save and to check that links still work. Those sites see an ordinary visit.
- The app works without any AI model. If you choose one that runs online, the pages it works on are sent to that provider under its own terms. With a model on your Mac they stay on your Mac. Locked folders are never sent.
- If you connect X or let an AI agent read your bookmarks, the app talks to them only while that is turned on.
- API keys are kept in the macOS Keychain.

## Limited use

The use of information received from Google APIs will adhere to the [Chrome Web Store User Data Policy](https://developer.chrome.com/docs/webstore/program-policies/), including the Limited Use requirements. What the extension reads is used for one thing: to save pages and bookmarks to the Mewshelf app on your Mac. It is not sold, not transferred to anyone, not used for advertising or to judge creditworthiness, and nobody reads it.

## Deleting your data

Delete a bookmark in Mewshelf, or delete the folder `~/Library/Application Support/Mewshelf` to remove everything. Removing the extension removes what it remembered in the browser.

## Questions

Write to [polka@samurin.anonaddy.me](mailto:polka@samurin.anonaddy.me) or open an issue. If this page changes, the date at the top changes with it, and [the history of the file](https://github.com/samurinmidjorney/mewshelf/commits/main/PRIVACY.md) shows what is different.
