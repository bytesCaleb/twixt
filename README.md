<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Twixt">
</p>

<h1 align="center">Twixt</h1>

<p align="center">
  Translation for the Mac that stays out of the way.<br>
  Read other languages where they are. Write in yours, send in theirs.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-lightgrey">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-orange">
  <img alt="Translation: OpenCodex, ChatGPT, DeepL or Apple" src="https://img.shields.io/badge/translation-OpenCodex%20%7C%20ChatGPT%20%7C%20DeepL%20%7C%20Apple-0f2b46">
</p>

<p align="center"><b>English</b> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="docs/images/selection.gif" width="760" alt="An English sentence is selected in an article. A small 文A button appears beside it; clicking it shows the Chinese translation, marked ChatGPT, with the original underneath, and clicking the word resilient shows its pronunciation and meanings.">
</p>

Twixt (from *betwixt*, "between") sits between your language and someone else's. It translates what you
select, what you type and what you capture, right where it is, with your ChatGPT plan or DeepL and your own
key, or with Apple's translation on your Mac when neither can answer.

Twixt optionally uses **OpenCodex** for selected text, drafts
and text extracted from screenshots. It uses GPT-6.2 Sol with medium reasoning and adds two draft shortcuts.
[Install Twixt](#install) and [set up OpenCodex](#set-up-opencodex) to use them.

| Double-tap | What happens |
| --- | --- |
| Left **Command ⌘** | Proofreads spelling, grammar and punctuation in the original language, preserving your voice. |
| Left **Option ⌥** | Places Mandarin in Simplified Chinese above the English translation. |
| Left **Control ⌃** | Translates between your two configured languages. You can change this shortcut in Settings. |

Select a passage to edit just that part, or leave the cursor in the field to process the whole draft.
Use **Restore Original** to undo a replacement. For example, double-tapping left Option on `ห้องพร้อมแล้ว` gives you

> 房间已经准备好了<br>
> The room is ready.

## What it does

### Select to read

Select text in any app and click the **文A** button that appears beside it, or Option-right-click the
selection. Text in another language comes back in yours, with the original underneath; click any word of the
original for its pronunciation and meanings from the dictionaries on your Mac. Text in your own language goes
into theirs. The buttons in the corner read it aloud and copy it.

### Translate as you type, both ways

<p align="center">
  <img src="docs/images/draft.gif" width="760" alt="A Chinese draft in a chat box becomes English after a double tap of the left Control key, with a Replaced · ChatGPT note under the caret. Then an English draft becomes Chinese the same way.">
</p>

Double-tap the left **Control** key in any text box, WeChat included, or record a shortcut of your own in
Settings. Under **General → Drafts**, click any of the three shortcut fields and press a key combination or double-tap an available modifier key. The whole draft, or only the part you
selected, is replaced in place. Twixt picks the direction: a draft in your language goes into theirs, and one
already in theirs comes back into yours, so you can check what you are about to send.
**Restore Original** puts the draft back, and your clipboard is left as it was.

### Screenshots, translated in place

<p align="center">
  <img src="docs/images/screenshot.gif" width="760" alt="An English product card is framed with the screenshot tool, and each paragraph's Chinese translation is drawn over it at the size of the original, with a short ChatGPT note below.">
</p>

Press **Control-Option-S** and frame an area. Each paragraph's translation is drawn where the paragraph was,
at the size of the original text; press **Space** to see the original and select text in it. The capture
toolbar also marks up (rectangles, arrows, pen, mosaic, text), copies, pins, takes scrolling captures of long
pages and extracts all the text. A small preview waits in the corner afterwards, and History keeps every
capture.

### Your ChatGPT plan

<p align="center">
  <img src="docs/images/settings-chatgpt.png" width="360" alt="ChatGPT settings: the signed-in account, Using ChatGPT plan, Translate with ChatGPT switched on, the model GPT-6.2-Sol at the speed Ultrafast with its default reasoning, Low, Manage Usage and Sign Out.">
</p>

With ChatGPT Plus or Pro, choose **Continue with ChatGPT** in Settings → ChatGPT and allow Twixt to use your plan
in the browser. There is no API key and nothing to register: Twixt signs in with Sign in with ChatGPT and
registers itself for your account during that first sign-in. With OpenCodex off, ChatGPT translates first and its
translations are marked ChatGPT. When it can't answer (a usage limit, no network), DeepL and then Apple's
translation take over.

Settings lists the models your plan offers, and the speeds each one has: Fast for every model, and Ultrafast for
GPT-6.2-Sol. A faster speed answers sooner and uses your plan faster. **Reasoning** offers the model's reasoning
efforts, as Codex names them, from Low to Max. Each model starts at its own default, and higher reasoning answers
later and uses more of your plan. Ultra and Persistent are Codex's modes for agent work, which translation can't
use. **Manage Usage** opens ChatGPT's own usage settings.

### Your keys, your quota

<table>
  <tr>
    <td><img src="docs/images/settings-deepl.png" width="360" alt="DeepL settings: characters left in a ring, two keys with what each has left, and a chart of the last 30 days by screenshot, selection and typing."></td>
    <td><img src="docs/images/settings-general.png" width="360" alt="General settings: screenshot shortcut, translate on release, preview, the selection button, my language and their language, backup translation, reading voice, history and interface language."></td>
  </tr>
</table>

Add as many DeepL API keys as you like, several at once. They are used in order; a key that is used up or
refused is set aside for a day and the next one takes over. Settings shows what is left and what you
translated each day. With OpenCodex and ChatGPT off and no key on macOS 26, Apple's on-device translation answers instead, and its
results are marked as such.

## Install

Open Terminal and run:

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"
```

It builds Twixt on your Mac and puts it in ~/Applications. No Apple developer account is involved: your Mac
signs Twixt with a certificate of its own. The first time:

1. If macOS offers to install the Command Line Tools, install them and run the command again.
2. Enter your login password when macOS asks, once. It lets your Mac trust that certificate, so Twixt keeps its
   permissions when it is updated.
3. Turn Twixt on in the two System Settings pages that open: **Accessibility** and
   **Screen & System Audio Recording**.

Run the same command to update. Details, and steps for an AI assistant, are in [INSTALL.md](INSTALL.md). Or ask
your assistant (Codex, Claude Code and the like):

> Install Twixt on this Mac by following https://github.com/bytesCaleb/twixt/blob/main/INSTALL.md

Requirements: macOS 14 or later; Apple's backup translation needs macOS 26.

### Set up OpenCodex

1. Install [OpenCodex](https://github.com/lidge-jun/opencodex#readme) on the same Mac. Configure a provider
   with access to `gpt-6.2-sol` using `ocx setup`. Keep your credentials in OpenCodex.
2. Start the proxy with `ocx start` and check it with `ocx status`. Twixt sends requests to
   `http://127.0.0.1:10100/v1/responses` without an authorization header. The local endpoint must accept
   these requests. Keep the proxy running while using these features.
3. Open **Twixt → Settings → General → Languages**, choose your language pair and enable
   **Use OpenCodex (GPT-6.2 Sol · Medium)** for ordinary translation.
4. Try typing `She have two blue notebook.` in TextEdit and double-tap left Command. You should see
   `She has two blue notebooks.` Double-tap left Option to get both Simplified Chinese and English.

The toggle controls ordinary translation only. Proofreading and bilingual translation always use OpenCodex.
If the proxy is unavailable, Twixt reports an error. Turn the toggle off to use your ChatGPT plan, DeepL with your own key or
Apple’s on-device translation on macOS 26 or later with both languages downloaded.

### Smart Context

In **Settings → Smart Context**, enable individual apps to share reference text with your OpenCodex provider. All apps start off. For selected text Twixt can include up to 500 characters on either side in the same accessible field. Slack desktop drafts can also include up to three recent visible messages from the focused channel or thread, capped at 500 characters each. Browser permissions apply to every site in that app.

Context is collected on demand for OpenCodex translation, proofreading and bilingual output. Twixt keeps the excerpts out of History and its logs. If the field or conversation cannot be identified, the action can still run with the draft alone.

## Everyday use

| To | Do |
| --- | --- |
| Translate a selection | Click **文A** beside it, or Option-right-click it |
| Look up a word | Click it in the original under a translation |
| Translate your draft | Double-tap left **Control** in the text box (select part of it to translate only that; change the shortcut in Settings) |
| Undo a draft translation | **Restore Original**, beside the caret or in the menu bar |
| Take a screenshot | **Control-Option-S** (change it in Settings) |
| Switch a translated screenshot to its original | **Space** |
| Close whatever Twixt shows | **Esc** |

Languages: every one DeepL translates into, over a hundred from Acehnese to Zulu. Pick yours and theirs in
Settings, where a search finds a language by its name in English or Chinese, its own name, pinyin or its code.
The interface is in English and Chinese.

### Links

For Shortcuts, Raycast, PopClip and the like:

- `twixt://translate?text=…` translates the text beside the pointer; without `text`, the clipboard's text.
- `twixt://translate?copy=1` also replaces the clipboard's text with its translation. A link's own `text` is
  never copied, so a web page can't put text of its choosing on your clipboard.
- `twixt://screenshot`, `twixt://history`, `twixt://settings`.

## Privacy

- OpenCodex receives the text you request for translation, proofreading or bilingual output, including text
  extracted from screenshots. The local proxy forwards it to the configured model provider.
- With OpenCodex and ChatGPT off, ordinary translation goes to DeepL (api.deepl.com, or api-free.deepl.com for a free key) with your own key, or
  stays on your Mac with Apple's translation. Once a week at most, as Settings opens, Twixt also asks DeepL
  which languages it translates into. When ChatGPT is the active provider, text goes to OpenAI
  (api.openai.com) first, as a request that isn't stored; signing in goes through auth.openai.com in your
  browser.
- Text in screenshots is read on your Mac. Dictionary entries and reading aloud use macOS's own dictionaries and
  voices.
- DeepL keys, the ChatGPT sign-in, the language pair and History are kept in ~/Library/Application
  Support/Twixt, readable only by you; History for as long as you choose in Settings. Signing out ends the
  ChatGPT session at OpenAI too. The log in ~/Library/Logs/Twixt.log holds times, lengths and results, never
  text.
- Twixt reads a text box or a selection only when you ask it to translate, and never a password field. To read
  a selection some apps show to nobody else, it presses Command-C for you and puts your clipboard back
  afterwards.

## FAQ

<details>
<summary><b>Why is there no app to download?</b></summary>

Apps from outside the App Store need a paid Apple developer account to open without warnings. Twixt is built
on your own Mac instead and signed with a certificate made there, which macOS trusts after you enter your
password once. The installer does all of it in one command, and updates the same way.
</details>

<details>
<summary><b>Why does Twixt need Accessibility and Screen Recording?</b></summary>

Accessibility lets it see the selection and the text box you are in, and replace a draft. Screen Recording lets
it capture the screen for screenshots. Both are asked for by macOS itself. Twixt never changes the privacy
settings on its own; the one thing it can do there, when you choose Ask Again (below), is clear its own Screen
Recording entry.
</details>

<details>
<summary><b>Screenshots don't start, though Twixt is turned on for Screen Recording</b></summary>

macOS asks for Screen Recording only once. After that the entry it keeps for an app can go out of date, for
example after the app was rebuilt, and then it looks turned on but doesn't work. Press the screenshot shortcut
again, or choose **Allow Screen Recording…** in Twixt's menu (it is there only while screenshots can't start),
and choose **Ask Again**. Twixt clears its own entry and macOS asks once more: turn Twixt on, then choose
**Quit & Reopen**. The same from Terminal: `tccutil reset ScreenCapture io.github.bytescaleb.twixt`, then press the
shortcut.
</details>

<details>
<summary><b>Do I need a DeepL key?</b></summary>

No. You can use OpenCodex without a DeepL key. With ChatGPT Plus or Pro you can sign in with ChatGPT instead (Settings → ChatGPT). A free DeepL API key
gives 500,000 characters a month. With all three off, macOS 26 uses Apple's on-device translation once its
languages are downloaded (Settings, Backup translation).
</details>

<details>
<summary><b>Does ChatGPT need an API key?</b></summary>

No. Twixt uses OpenAI's Sign in with ChatGPT for open-source apps: you sign in and allow Twixt to use your plan
in the browser, and translations count toward your ChatGPT plan's usage. On Plus, that usage is shared with
every other app that uses your plan. You can see it, limit it or disconnect Twixt in ChatGPT's usage settings.
</details>

<details>
<summary><b>Which apps does draft translation work in?</b></summary>

Most of them: Mac apps, browsers and Electron apps, and WeChat, whose editor shows nothing to other apps and is
handled on its own. If a box can't be changed safely, the translation is copied instead and Twixt says so.
</details>

## Uninstall

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/uninstall.sh)" twixt
```

Add `--all` after `twixt` to remove your DeepL keys, the ChatGPT sign-in and the signing certificate too.

## Credits

The screenshot tools come from [SnipSnap](https://github.com/iskf/SnipSnap) (MIT); SnipSnap/UPSTREAM lists what
was changed. SnipSnap's own app shell (its menu bar item, settings window, global hotkeys and update check),
its input translation and its screenshot history are not built into Twixt. Its translation services (Google,
MyMemory, DeepL and AI providers) are still in the source, behind buttons Twixt replaces with its own, so they
are never called.

## License

MIT; see [LICENSE](LICENSE).

