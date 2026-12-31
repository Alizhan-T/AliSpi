# Changelog

## 0.5.3

- **Videos are found again when their title does not repeat the query.** 0.5.2 dropped them; now they only come after those that name the subject.
- **Live Reader:** when the spider has read a page, it goes down to the list, ties the next one and drags it up to read. It goes on until every page is read, also after the search.
- The list shows what is next and what is already read.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.5.2

The search was checked with real queries on live sites, and what did not fit was fixed.

Includes 0.5.1: in the Live Reader the spider now walks over the real words of the page, and the panel shows everything read so far.

- **Finds are about the subject itself.** A search for pilaf no longer brings pages about cooking in general, and a search for a crawler no longer brings a terminal.
- **Much faster when YouTube does not answer.** AliSpi goes to other sites at once instead of asking YouTube for minutes.
- The second wave asks about a real topic of the first one instead of random words from it.
- One video uploaded twice is found once. Pages with results of other searches and live channels are left out.
- Saved videos are named after the find and not after hashtags.
- The main points of the report no longer have advertising lines and torn sentences.
- Topics of code projects no longer come from badges and commands.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.5.1

- **Live Reader:** the spider walks over the real words of the page and they rise under its feet. Before, it only drew a frame in an empty place.
- The reader shows more of the page and, below it, everything read so far. Click a page to read it.
- Each page stays on screen long enough to be followed.
- Invisible letters no longer leave holes in titles.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.5.0

**The spider goes deeper**

- Articles are read to the end, including the ones split into several pages.
- **Deep hunt** (Options) goes on by links from page to page. It stays on the subject, obeys robots.txt, asks each site slowly and stops by itself when new pages only repeat what is already found.
- **Enough** finishes the search at once and makes the report from what is found.

**The map**

- The list of links on the left is now a living map: topics grow while the spider reads, with the number of pages that speak of each.
- Click a topic to see only its pages. **Dig here** looks closer at it, **Not this** leaves it out of the report.
- **Already clear** shows the main points with their sources. All the links are in one closed list below.

**The hunt**

- The web is visible: the spider weaves a net around a passage, tears it off the page and drags it to the map on its threads.
- A word rises under the spider's feet.
- It reads down the page, opens next pages and links, and leaves pages covered by a pop-up window.

**The report**

- Opens inside AliSpi. A link shows the site at the very passage, **Back to the report** returns to the same line, and the PDF is saved with one button.

**Also**

- AliSpi says when a new version is out. It asks GitHub once a day and sends nothing about you or your searches.
- Stopping no longer lets files finish saving in the background.
- A web page can no longer make AliSpi open addresses on this computer or in the home network.
- The report warns about install commands that download code and run it at once.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.4.2

- The chosen language is kept between launches. The first time, AliSpi follows the language of the Mac.
- Menus, examples, statuses and the API key window are in English too when English is chosen.
- The spider no longer waits again and again at a page that asks to prove being human.
- The counter in the Hunt view includes the passage being marked right now, and a page opened again is not counted twice.
- The summary counts the videos that were found while saving.
- More titles glued together from several search results are cut to the first one.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.4.1

Includes everything planned for 0.4.0, which was not released on its own.

**The report**

- **A report instead of a pile of files:** every search ends with one page, `Open me.html`. It has the main points with a link to where each came from, a search box, filters and a PDF button, and it works offline. The new **Open report** button opens it.
- **Projects:** stars, licence in plain words, last change, whether the project is alive or abandoned, install commands and the keys it needs. The description and the code are saved next to it; AliSpi never runs that code. Saving code can be turned off in Options.
- **Papers:** open-access PDFs are saved, with ready reference list entries (GOST, APA, BibTeX).
- **Articles** are saved as full texts and can be read inside the report.
- **New folder layout** with plain names: Projects, Articles, Papers, Videos, Data. The `.webloc` files are gone.
- One page is no longer found twice when its address is written in two ways.
- Far fewer requests to the translator. If it still refuses, your own language model takes over when you have added a key, and the report says so when some texts stay untranslated.

**The spider**

- **One spider everywhere:** thin straight lines, a dot on every joint and a narrow body with a red mark. It replaces the different spiders of the Hunt view, the graph, the reader, the desktop, the intro and the report, stays sharp on light and dark pages and keeps all seven colours.
- **You can see it read:** in the Hunt view the feet stand on words and frame them. Words from your query turn red, and red threads lead to them from the spider.
- A page that only asks to prove being human is no longer "read": the saved text is shown instead. Pages you open yourself are left as they are.
- **A new icon** with the same spider on the letter A.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.9

- **The graph is now the spider's living brain:** finds are scattered in clusters by kind, better matches are larger, and the dots around a find show how much text it brought. The spider walks from one to the next and leaves silk behind, while the view moves closer to what it is reading. Point at a find to call the spider and see what is there.
- **Past searches stay as distant constellations.** Only the number of finds is remembered, never the queries.
- **Spider colours:** seven to choose from in Options.
- **Hunt view:** ticks beside the scroll bar show where the marked passages are, with a counter of finds. When a site does not open, a banner says that you are looking at saved text. The spider walks over pages with text and opens video pages only when you ask.
- Finds on the desktop no longer line up in two columns when the window is large, and do not cover its controls.
- Titles glued together from several search results are cut to the first one.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.8

- **Age question on sites:** once you have confirmed being 18 or older in Options, AliSpi answers a plain "Are you 18?" itself, in the Hunt view and in Browser Mode. Checks by document, face or card, dates of birth and sign-ins are left to you.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.7

- **Keeps looking for videos much longer:** up to six rounds of search with different wording, more result pages and more sites, until the number you chose is saved or nothing has worked for 10 minutes.
- Sites that do not answer from your network are found at once and skipped, so time goes to the ones that work. The result says how many there were.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.6

- **New Hunt view:** real pages open inside AliSpi, the spider walks over them, marks the matching passages and throws the finds into the list on the left. The built-in browser keeps no cookies or history.
- **If a site does not open, AliSpi goes to the next one:** when videos cannot be downloaded, it searches other sites and keeps trying until it has the number you chose. A site that is blocked, unreachable or limiting downloads is skipped at once.
- Failures are listed once per site.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.5

- **Clear reasons when a video is not downloaded:** the site cannot be reached from this network, access refused, not available in your country, removed, or its page could not be read. The full error goes to `~/Library/Logs/AliSpi/backend.log`.
- **Source map:** sources are spread over the whole height, so circles and names no longer overlap in a large window.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.4

- **YouTube limits:** when YouTube temporarily limits downloads, AliSpi stops asking it, moves on to other sites and says so, instead of "login required".
- **Stopping a search really stops it:** background video processing ends, unfinished files are removed, and the search can be stopped while an answer is being written.
- **No leftovers after a crash or force quit:** the local backend stops with the app, so the next version never talks to an old one.
- **Gemini:** answers no longer come back empty, and the default model is now `gemini-3.5-flash-lite`, because new keys may not have access to 2.5.
- **Safety:** queries in any language are also checked by their English translation.
- Error messages are shown in full in Live Reader.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.3

- **Full videos first:** Shorts and videos under a minute now rank below full-length ones, in both normal and Browser Mode. Ask for "shorts" or «короткие видео» and they come first as before.
- **Shortcuts work in the app:** ⌘K shows or hides the window, ⌘O toggles the spider, ⌘R stops the search. Before, they worked only with the menu bar menu open. They are also listed in the new «Паук» menu.
- The search field is ready to type right after launch, and the blue outline around the first button is gone.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.2

- **Choose how many videos to download:** from 1 to 20 in Options. AliSpi downloads exactly that many and replaces a failed video with the next match.
- **Better understanding of queries:** research papers lead when you look for articles, essays or coursework; videos lead when you ask for videos; crypto and other topics get news, sites and discussions.
- **Adult content (18+)** is off by default. It can be unlocked after an age confirmation and applies only to queries that explicitly ask for it. Queries and results involving minors or missing consent are always blocked.
- **The spider keeps searching:** it prowls across the screen until everything is found and downloaded, instead of going home.
- New launch animation, and result folders are named after the query.
- News articles and music are no longer mistaken for videos, and unrelated videos linked from pages are skipped.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.1

- **A regular macOS window:** close, minimize and full-screen buttons, free resizing, and it no longer stays on top of other apps. The size and position are remembered.
- **Mini mode** is now the only one that floats. It turns on by itself during a browser search, so progress and CAPTCHA requests stay visible.
- Closing the window keeps AliSpi in the Dock; click the icon to open it again.
- The source map no longer shows languages that are not being searched, and the portal circle appears only during a hunt.

> Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.

## 0.3.0

First public release under the name **AliSpi** (previously Arachnid).

### New

- **Browser Mode:** searches Google, Yandex, Bing, DuckDuckGo and YouTube in the real browsers installed on your Mac, in visible windows with a separate profile. CAPTCHAs are never bypassed: AliSpi shows a banner and waits for you.
- **Videos up to 720p, any length,** saved as MP4 together with page texts and a summary.
- **Visible progress** and a "Done" card that also says what did not work and why.
- **The spider follows your cursor** while it waits for the next search.
- **Standalone app:** Python, ffmpeg and the backend are inside. No Homebrew or Terminal needed.
- **API keys are stored in the macOS Keychain** and survive a restart. Keys are optional.

### Better search

- Searches in the language of your query plus English by default; 6 or 10 languages are an option.
- Off-topic results are dropped, and GitHub results are ranked by relevance instead of stars.
- Developer and research sources join in only when the query calls for them.

### Security

- The local API accepts requests only from this Mac's own app, not from websites open in a browser.

### Known limits

- Apple Silicon and macOS 14 or newer only.
- Not notarized by Apple: on first launch allow it in **System Settings → Privacy & Security → Open Anyway**.
- Search engines change their pages and may ask for a human check, so an engine can occasionally return nothing.
- Download only videos you have the right to save.
