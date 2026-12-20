# Twixt changes

## 1.7.3 (2026-12-21)

- Screenshots, draft translation and the selection button work again when macOS leaves secure input on after
  the Mac is unlocked. The lock screen turns it on for its password and sometimes keeps it, through locking and
  unlocking again, until the next log out. Twixt then answered every screenshot with "Leave the password field
  first", every draft with "Secure input is on", and showed no selection button. Secure input that the lock
  screen holds while the screen is unlocked is now set aside. Secure input that another app turns on still stops
  all three, and a password field is still never read.

## 1.7.2 (2026-12-14)

- Settings → ChatGPT has Reasoning under Speed, with the reasoning efforts the chosen model offers that a
  translation can ask for, named as in Codex: Low, Medium, High, Extra High and Max for the current models. The
  model's own default is marked and stays selected until you pick another. Higher reasoning answers later and uses
  more of the plan. Ultra and Persistent, which the models also list, are Codex's modes for agent work and the
  Responses API refuses them, so Settings leaves them out. Measured with one sentence on GPT-6.3-Astra: Low 2.2 s,
  Medium 2.5 s, High 3.2 s, Extra High 3.0 s, Max 4.0 s.
- The log names the reasoning effort of each ChatGPT request after its speed, when one is chosen.

## 1.7.1 (2026-12-14)

- Settings → ChatGPT has a Speed beside the model, with the faster speeds the chosen model offers ChatGPT plans:
  Fast for each model, and Ultrafast for GPT-6.2-Sol. Standard stays the default. A faster speed answers sooner
  and uses the plan's usage faster. Twixt names them as OpenAI's model list does (Fast is "priority"); the name
  "fast" from the API's own documentation is refused for ChatGPT plans. Measured with three sentences:
  GPT-6.2-Sol took 2.7 s standard, 2.1 s Fast and 1.6 s Ultrafast.
- The log names the speed of each ChatGPT request after its model.
- The README's demos show translations marked ChatGPT, and Settings → ChatGPT.

## 1.7.0 (2026-12-14)

- Twixt can translate with your ChatGPT plan, without an API key. In Settings → ChatGPT, Continue with ChatGPT
  opens the browser, where you sign in and allow Twixt to use your plan. It uses OpenAI's Sign in with ChatGPT for
  open-source apps: the first sign-in registers Twixt for your account and workspace, and OpenAI issues the client
  ID that later sign-ins reuse, so there is nothing to register beforehand. Twixt checks the ID token's signature
  against OpenAI's published keys, and its issuer, audience, expiry and nonce, before it counts you as signed in.
- While you are signed in, ChatGPT translates first, with the model chosen in Settings (the account's first one
  until you pick another); DeepL comes next and Apple's translation last. Selections, drafts and screenshots all
  go through it, and its translations are marked ChatGPT, as Apple's are marked System translation. Translate with
  ChatGPT switches it off without signing out.
- The sign-in and its tokens are kept in chatgpt.json in Twixt's folder, readable only by you. The access token is
  renewed before it runs out, one renewal at a time. Sign Out ends the session at OpenAI too and keeps the account's
  client ID for the next sign-in; Use Another Account registers another one.
- When ChatGPT answers that the plan's usage limit is reached, Twixt leaves it alone for ten minutes and DeepL or
  Apple's translation answers meanwhile. Settings shows it, with Manage Usage, which opens ChatGPT's usage settings.
- The log notes each ChatGPT request's number of texts, length, model, result and time, never the text.

## 1.6.7 (2026-12-03)

- The draft translation's shortcut can be changed in Settings → General → Drafts, recorded the way the
  screenshot shortcut is: any key combination with ⌃, ⌥ or ⌘, or a double tap of one modifier key (Control,
  Option, Command or Shift, left or right). A double tap of left Control stays the default. The screenshot
  and draft shortcuts can't share a combination; Settings says which one already has it.
- A double tap of the draft shortcut in Twixt's own windows does nothing, so Settings can record one.

## 1.6.6 (2026-12-03)

- Draft translation works in the ChatGPT and Codex app again. Like other Chromium-based apps, it shows the text
  boxes on its pages to accessibility only while an assistive app is around, and stops a while later; 1.6.5
  found the message box only while something else kept the app awake. Twixt now wakes it the way Chromium
  expects, by asking for the app's role, and waits up to a second for the text box to appear. The same goes
  for Chrome, Slack and other Chromium-based apps.
- My language and Their language offer every language DeepL translates into: 120 today instead of 10. Each
  opens a list with a search field that finds a language by its name in English or Chinese, its own name,
  pinyin or its code; Up and Down move, Return picks. Twixt asks DeepL for its current list at most once a
  week, as Settings opens, and otherwise keeps the one it has.
- Screenshot text recognition and reading aloud follow: text recognition is told both languages when macOS
  reads them both and otherwise finds the languages itself, and reading aloud uses any voice of a language
  when none is installed for its region.
- When DeepL can't translate into the chosen language, Twixt says so and suggests choosing another in Settings.

## 1.6.5 (2026-12-02)

- Draft translation works in the ChatGPT and Codex app. Like some other Chromium-based apps, it doesn't tell
  macOS which element has the keyboard focus, so a double-tap of left Control answered "Click into a text field
  or select text first" even with the caret in its message box. Twixt now asks the app itself and, if needed,
  looks in its front window for the text box that says it is focused.

## 1.6.4 (2026-12-02)

- When screenshots can't start because Screen Recording isn't working, Twixt now says what to do. The first
  try still leaves the asking to macOS. From the second, a dialog explains that a setting which looks turned
  on can be out of date, and offers Ask Again: Twixt clears its own Screen Recording entry, and only that, so
  macOS asks once more. Until screenshots can start, Twixt's menu also shows Allow Screen Recording…, which
  opens the same dialog. A scrolling capture that finds the permission gone does the same.
- The README, its Chinese version and INSTALL.md say what to do when screenshots don't start though Twixt
  looks turned on, including the Terminal command for the same reset.

## 1.6.3 (2026-12-01)

- Restore Original works in WeChat again, from the note beside the caret and from the menu. The helper that
  puts a WeChat draft back was let go as soon as its first step started, so the draft stayed translated and
  Twixt stayed busy: every later translation, in any app, answered "Still translating the last one".
- Putting a draft back gives up after 40 seconds at most, as a translation does, so it can no longer hold up
  the translations after it.
- The log notes where the Restore Original note was shown and what took it away: a click (and where), a key,
  or the six seconds running out.

## 1.6.2 (2026-12-01)

- The Restore Original button on the note beside the caret works when the note follows another one, such as
  after a whole draft was restored and a sentence translated next. The old note used to fade out first, and
  for a moment the new one still sat at the old place, so a click on it reached the window underneath.
  Twixt's notes and translations now appear and go without a fade.

## 1.6.1 (2026-12-01)

- Screenshot translation keeps a heading apart from the text under it: lines whose text sizes, judged from how
  wide they are for their letters, differ by more than a third are separate paragraphs. A heading close above
  its text used to be translated together with it.
- Each line of a translation has its letters in the middle of the line, and the first line sits where the
  original's first line was; the translation no longer sinks to the bottom of a button or runs out below it.
- A one-line label that starts where no other text does, such as a button or a tab, keeps a shorter
  translation centred on it. Text that lines up with the rest still starts at its left edge.

## 1.6 (2026-12-01)

- Transpose is now Twixt, since another Mac translation app already has that name. The app is
  ~/Applications/Twixt.app, its identifier io.github.bytescaleb.twixt and its links twixt://. As a new app,
  it needs Accessibility and Screen & System Audio Recording turned on again.
- DeepL keys, the language pair, History and the signing certificate are kept together in
  ~/Library/Application Support/Twixt; the folder is readable only by its user.
- twixt://translate?copy=1 copies only the translation of the clipboard's own text. A link's text is shown and
  never copied, so a web page can no longer put text of its choosing on the clipboard.
- The clipboard is put back in every case where Twixt pressed Command-C or pasted for you: also when the check
  of a selected draft failed, when you moved to another window while a selection was read, when the WeChat
  draft changed meanwhile, and when writing to the clipboard failed.
- SnipSnap's app shell, update check, input translation and screenshot history are no longer built in.
- Restore Original leaves a line in ~/Library/Logs/Twixt.log, as a translation does: done, or why not.
- The source is laid out for sharing: Twixt/, scripts/, tests/, an MIT license, and no personal names.
- The README shows each feature with a short demo drawn from Twixt's own views, and has a Chinese version.

Versions before 1.6 were called Transpose.

## 1.5.4 (2026-12-01)

- An installer for anyone: install.sh checks the Mac (macOS 14 or later, Apple's Command Line Tools), fetches
  the source when run straight from the web, builds Transpose, signs it, puts it in ~/Applications and starts
  it; the first time it opens the two privacy pages Transpose needs. Run again, it updates in place.
  install.sh --check says what is installed and how it is signed; uninstall.sh removes Transpose, and with
  --all its DeepL keys and signing certificate too.
- Every Mac signs Transpose with a certificate of its own, made by the installer and trusted for code signing
  for that user after one password dialog, so its permissions survive updates without an Apple developer
  account. If the dialog is declined, Transpose is signed ad hoc and still works; macOS then asks for its
  permissions again after each update. A Mac that already has a certificate keeps it, and with it the
  permissions already given.
- Builds for the Mac's own processor, Apple silicon or Intel.
- README.md and INSTALL.md, with steps for an AI assistant doing the install: the password goes only into
  macOS's own dialog and the DeepL key only into Settings, never into a chat.

## 1.5.3 (2026-12-01)

- Words are looked up on the foreign side of a translation. For a selection in my own language the bubble
  no longer shows the selection again under the translation; the translation's own words are the ones to
  click. A selection in another language still shows under its translation, with its words to click.
- A dictionary entry shows one British and one American pronunciation instead of every variant.

## 1.5.2 (2026-12-01)

- Screenshot translation writes each paragraph's translation where the paragraph was, at the size of the
  original text (judged from how wide its lines are for the letters they hold), wrapped to the paragraph's
  width; a one-line paragraph runs on to the right while nothing is in the way. A translation that needs more
  room grows downward and moves the paragraphs under it down, and the window grows to fit, moving up if it
  would run off the screen. Nothing is made smaller or cut off. Clicking a paragraph shows it in the bubble
  with its original.
- The bubble shows the original under the translation. A word of it is underlined under the pointer, and
  clicking it shows its dictionary entry; clicking it again hides the entry. A single word still shows its
  entry straight away.
- Copy is a button at the top right, beside the speaker; clicking the translation no longer copies it. The
  button shows a tick for a moment after copying.

## 1.5.1 (2026-12-01)

- Screenshot translation keeps each line's translation on that line again, as before 1.5: a paragraph is
  still translated whole, then shared back out over its lines by width, at one size for the paragraph; a
  short last line may run on to the paragraph's right edge. Clicking a line shows the whole paragraph's
  translation. 1.5 had laid each paragraph out as one wrapped block, which changed the layout.
- The dictionary entry ignores punctuation and quotes around the selected word, and a single word in my own
  language shows how it is said in the other language, from the bilingual dictionary.
- Reading aloud uses the best voice installed for the language (Premium, then Enhanced, then the system's),
  never a novelty or character voice. Settings shows the reading voice, with Download Voices opening System
  Settings' Read & Speak while only a compact voice is installed.

## 1.5 (2026-12-01)

- When DeepL can't answer (no key, every key used up or refused, no network), Apple's translation on this
  Mac takes over on macOS 26 with both languages downloaded. Its translations are marked "System
  translation" in the bubble, for a moment under a screenshot, and in the note after a draft is replaced.
  Settings shows whether it is ready under Languages, with Download Languages when it is not.
- Screenshot translation joins wrapped lines into paragraphs and translates each paragraph whole; the
  translation wraps over the paragraph's lines at the largest size that fits.
- A selected foreign word shows its pronunciation, kind and first senses from macOS's dictionaries under
  its translation.
- A speaker button beside a translation reads the foreign side aloud: the selection when it is in another
  language, otherwise the translation. Click it again to stop.
- transpose://translate?text=... translates a text beside the pointer (the clipboard when there is no
  text); &copy=1 also copies the translation. transpose://screenshot starts a screenshot.

## 1.4.3 (2026-12-01)

- Extract Text answers at once: the progress circle shows while the text is read, then all of it is copied,
  lit up on the screenshot, and "Text copied" shows under it for a moment. Part of it can still be selected
  and copied with Command-C. With no text in the area it says so. Before, the screenshot only stayed in place
  with nothing to show that anything had happened.

## 1.4.2 (2026-12-01)

- Arrows end in a sharp point; the shaft stops at the base of the head, where its round end used to show
  past the tip.
- Settings no longer covers the top of the DeepL pane with a dark band the first time the pane is opened.
  Panes switch without a crossfade, which on macOS 26 left the pane's scroll view with a frosted band the
  height of the toolbar.

## 1.4.1 (2026-12-01)

- The button beside a selection and the scrolling capture's buttons are plain dark circles again instead of
  Liquid Glass; the selection button's A, its arc and the Finish button use the app icon's blue.
- The menu bar icon is the app icon's capture frame around 文.

## 1.4 (2026-12-01)

- An app icon: a capture frame around 文 and A on a graphite square. It is drawn by icon/AppIcon.swift when
  the app is built.
- The button beside a selection is a round Liquid Glass button with 文A, the icon's two characters. While a
  translation runs, the same circle shows a short arc running round its edge, and the seconds after two.
- The scrolling capture shows only the stitched image, sized to the picture, with two round glass buttons
  under it, Cancel and Finish; no panel around them. Systems before macOS 26 get frosted circles instead.

## 1.3.1 (2026-12-01)

- Cancel (×) and Esc end a screenshot at once, also with a tool picked or a mark just drawn. A right-click
  still clears the frame to choose another area; Esc while typing a text mark only drops that text.
- The scrolling capture panel's Cancel and Finish are small buttons on the right instead of a wide bar.

## 1.3 (2026-12-01)

- Right after a draft is replaced, a small "Replaced" note with an undo button sits under the caret for six
  seconds. It restores the original as the menu's Restore Original does, and is there when the menu bar icon
  is hidden behind the camera housing. Typing or clicking elsewhere closes it.
- The scrolling capture panel uses the capture toolbar's dark panel and accent colour and shows only the
  stitched image, its height, Cancel and Finish.
- Scrolling capture frames the right area on Retina displays, and no longer drops or garbles rows when a
  page is still drawing as it scrolls.
- A pin's Translate and Extract Text read it with DeepL and show the result over the pin.
- Pins are no longer written to disk; the empty folder earlier versions left is removed.
- The scrolling capture panel and pins follow the interface language.
- Hammerspoon is no longer needed: double-tap left Control, the translate button beside a selection and
  Option-right-click are part of Transpose.

## 1.2

- Screenshots taken inside the app, with a preview in the lower-right corner, History, a DeepL key pool with
  quota charts, and English and Chinese interfaces.
