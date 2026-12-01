# Twixt

Translation for the Mac that stays out of the way: what others write comes in, in your language; what you write
goes out, in theirs. It uses DeepL with your own key, or Apple's translation on your Mac when DeepL can't answer.

- **Selections**: select text in any app and click the small 文A button beside it (or Option-right-click it).
  A selection in another language shows its translation with the original under it; click any word of the
  original for its dictionary entry. A selection in your own language shows its translation, whose words you
  can click.
- **Drafts**: double-tap the left Control key in any text box, WeChat included, to replace the draft (or the
  selected part of it) with its translation. Restore Original puts it back.
- **Screenshots**: Control-Option-S, or a shortcut of your own. Mark up, copy, pin, scroll for a long capture,
  extract the text, or translate it in place: each paragraph's translation where the paragraph was, at the
  original size.
- **Read aloud**, **History**, and a **DeepL key pool** with quota charts.

English and Chinese interfaces. macOS 14 or later; Apple's backup translation needs macOS 26.

## Install

Open Terminal and run:

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"
```

It builds Twixt on your Mac and puts it in ~/Applications. No Apple developer account is involved: your Mac
signs Twixt with a certificate of its own. The first time, macOS asks for your login password once (to trust
that certificate, so Twixt keeps its permissions when it is updated), and you turn Twixt on in Accessibility
and in Screen & System Audio Recording. Run the same command to update. Details, and steps for AI assistants,
are in [INSTALL.md](INSTALL.md).

Or ask your AI assistant (Codex, Claude Code and the like):

> Install Twixt on this Mac by following https://github.com/bytesCaleb/twixt/blob/main/INSTALL.md

To remove it:

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/uninstall.sh)" twixt
```

Add `--all` after `twixt` to remove your DeepL keys and the signing certificate too.

## Links

For Shortcuts, Raycast, PopClip and the like:

- `twixt://translate?text=…` translates the text beside the pointer; without `text`, the clipboard's text.
- `twixt://translate?copy=1` also replaces the clipboard's text with its translation. A link's own `text` is
  never copied, so a web page can't put text of its choosing on your clipboard.
- `twixt://screenshot`, `twixt://history`, `twixt://settings`.

## Privacy

- Text you translate goes to DeepL (api.deepl.com, or api-free.deepl.com for a free key) with your own key, or
  stays on your Mac with Apple's translation. Twixt connects to nothing else.
- Text in screenshots is read on your Mac. Dictionary entries and reading aloud use macOS's own dictionaries and
  voices.
- DeepL keys, the language pair and History are kept in ~/Library/Application Support/Twixt, readable only by
  you; History for as long as you choose in Settings. The log in ~/Library/Logs/Twixt.log holds times, lengths
  and results, never text.
- Twixt reads a text box or a selection only when you ask it to translate. To read a selection some apps show
  to nobody else, it presses Command-C for you and puts your clipboard back afterwards.

## Credits

The screenshot tools come from [SnipSnap](https://github.com/iskf/SnipSnap) (MIT); SnipSnap/UPSTREAM lists what
was changed. SnipSnap's own app shell (its menu bar item, settings window, global hotkeys and update check),
its input translation and its screenshot history are not built into Twixt. Its translation services (Google,
MyMemory, DeepL and AI providers) are still in the source, behind buttons Twixt replaces with its own, so they
are never called.

## License

MIT; see [LICENSE](LICENSE).
