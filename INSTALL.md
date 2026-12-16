# Installing Twixt

## On your own

1. Open Terminal and run:

   ```
   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"
   ```

2. If macOS offers to install the Command Line Tools, install them, then run the command again.
3. When macOS asks for your login password, enter it. This happens once: it lets your Mac trust the
   certificate Twixt is signed with, so its permissions survive updates.
4. In System Settings (two pages open by themselves), turn on Twixt under **Accessibility** and under
   **Screen & System Audio Recording**.
5. Optional: with ChatGPT Plus or Pro, choose **Continue with ChatGPT** in Twixt Settings → ChatGPT and allow
   Twixt to use your plan in the browser; no API key is needed. Or add a DeepL API key (a free one gives 500,000
   characters a month) in Twixt Settings → DeepL. Without either, macOS 26 uses Apple's own translation once its
   languages are downloaded (Settings → General → Backup translation).

To update, run the same command. To check what is installed, add `twixt --check` to it:

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)" twixt --check
```

To remove Twixt (add `--all` after `twixt` to remove the DeepL keys and the signing certificate too):

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/uninstall.sh)" twixt
```

## For AI assistants

You are installing Twixt for the person at this Mac. Work in their Terminal, step by step, and tell them
in plain words what each step is for.

1. Check the Mac: `sw_vers -productVersion` must be 14 or later. If it isn't, stop and say so.
2. Check the tools: `xcrun --find swiftc`. If it fails, run `xcode-select --install`, ask the person to
   finish the installer that appears, and wait until `xcrun --find swiftc` succeeds.
3. Install: `/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"`.
   Don't use sudo. The installer writes to ~/Applications and ~/Library and opens apps, so if your commands
   run in a sandbox, ask for permission to run this one outside it. Allow it up to ten minutes: the first
   build takes a few, and it waits while the person answers the password dialog.
4. The first time, macOS shows a password dialog to trust Twixt's signing certificate. Ask the person to
   type their password into that dialog. Never ask for the password in the chat, and never type it yourself.
   If they decline, Twixt still installs, signed ad hoc, and macOS asks for its permissions again after
   each update; running the installer again later offers the dialog again.
5. Confirm it worked: run the command from step 3 with ` twixt --check` added at the end.
6. Permissions can only be given by the person. Ask them to turn Twixt on in the two System Settings pages
   the installer opened. To open them again:
   `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"` and
   `open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"`.
   If screenshots still don't start with Twixt turned on, macOS's entry for it is out of date. Ask the person
   to press the screenshot shortcut again and choose Ask Again, or run
   `tccutil reset ScreenCapture io.github.bytescaleb.twixt` (it clears only Twixt's own entry), then have them
   press the shortcut, turn Twixt on when macOS asks, and choose Quit & Reopen.
   Don't edit the privacy database, and don't turn off Gatekeeper or System Integrity Protection.
7. ChatGPT and DeepL are optional. With ChatGPT Plus or Pro, the person can choose Continue with ChatGPT in Twixt
   Settings → ChatGPT and allow it in the browser; only they can sign in. If they have a DeepL key, ask them to
   add it in Twixt Settings → DeepL (the + button). Don't ask them to paste a key, a password or a sign-in link
   into the chat.
8. Show them how to use it: select text anywhere and click the 文A button beside it; double-tap the left
   Control key in a text box to translate the draft (Settings can change that shortcut); press Control-Option-S
   for a screenshot.

To update later, run step 3 again. To remove Twixt, run the uninstall command under "On your own".
