<p align="center">
  <img src="InputMethod/Icons/WordHint.png" width="104" alt="Wisp">
</p>

<h1 align="center">Wisp</h1>
<p align="center">Find the English word you’re reaching for, right where you type.</p>
<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="LICENSE">MIT</a></p>

Wisp is a macOS input source for people who write in English and sometimes think in Chinese. By default, a small icon beside the caret shows whether draft history is on (yellow dot) or off (gray dot). **Press Tab alone** to ask for a hint. The strip stays the same height as words appear. Editing collapses the result. Wisp never inserts a suggestion, rewrites your draft, or submits a message.

<p align="center"><img src="Docs/status.png" height="30" alt="History off">　<img src="Docs/status-recording.png" height="30" alt="History on">　<img src="Docs/words.png" height="30" alt="Word suggestions after opti and Tab"></p>

> **Before you start**
>
> Suggestions are online. With Wisp selected, pressing Tab for word hints can send the **entire eligible field** (up to 2,048 UTF-16 units) as context through your local Pi CLI to DeepSeek. Grammar review sends only the current sentence. Typing and pausing never request hints. Requests can include private text and may incur charges. Switch away from Wisp or stop the assistant before typing anything sensitive.

## Try it

Type one of these examples in a blank TextEdit document. Leave the cursor at the end and press Tab.

| Before pressing Tab | A possible hint |
| --- | --- |
| `I want to opti` | **optimize** |
| `The first opti` | **option** |
| `We need to youhua'` | **optimize** |
| `I feel 生气` | **angry** |
| `At the zoo we saw big cats. I saw a shizi'` | **lion** |
| `She go home.` followed by a space | **She go → She goes** with an expandable explanation in Chinese |

- **English prefixes** require at least two letters. Up to four suggestions must match the entire prefix and add at least one letter. Unmarked Latin letters are always interpreted as English.
- **Pinyin** uses joined syllables without tones followed immediately by a single quote `'`. Smart quotes `‘` and `’` work too. A semicolon does not mark pinyin. The quote stays in your draft and is excluded from the clue.
- **A space before the caret** starts a grammar and usage check when you press Tab. In mid-sentence, the check includes the words after the caret. After sentence-ending punctuation and a space, it checks the sentence you just finished. Expand a row for an explanation in Simplified Chinese. Click **收起** to collapse the panel.
- When Wisp accepts Tab, the caret stays in place and no tab character is inserted. Modified keys such as Shift+Tab retain their normal behavior.

<p align="center"><img src="Docs/pinyin.png" height="30" alt="Wisp suggests optimize after youhua' and Tab"></p>

<details>
<summary>See a grammar check with six separate suggestions</summary>

<img src="Docs/grammar.png" width="528" alt="Six grammar suggestions. The first row explains why she go becomes she goes.">

</details>

## Build and install

This is a source release. You need a Mac with Apple’s Command Line Tools, including Swift, Make, and the macOS SDK. The build and offline tests do not need a model account.

```sh
git clone https://github.com/Maxyann/Wisp.git
cd Wisp
make
make test
```

For live hints, Wisp currently expects Node at `/opt/homebrew/bin/node` and the [Pi coding agent](https://github.com/earendil-works/pi/tree/main/packages/coding-agent) at `/opt/homebrew/bin/pi`. The tested setup used Pi 1.11.0 and Node 26.8.1 on Apple silicon. Other install paths require adjusting [Pi.swift](Sources/Pi.swift) and [Command.swift](Sources/Command.swift).

1. Set up [DeepSeek access in Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/providers.md). Wisp requests `deepseek-flash` using Pi’s existing configuration. Check model access with `make test-ime-model` if desired. This sends fixed synthetic examples online.
2. Run `make install-ime`. This installs the locally signed input source in `~/Library/Input Methods/WordHintIME.app` and requests registration. Approve Wisp in macOS Keyboard settings if prompted. Check with `.build/register --status`.
3. The app that launches the assistant, such as Terminal, needs **System Settings → Privacy & Security → Accessibility** access. Wisp exits if access is missing.
4. Start the assistant from the project directory and select **Wisp** in the macOS input menu.

```sh
./wisp start-ime --send-to-pi
./wisp status
```

Switch to another input source to pause hints. To stop the assistant, run `./wisp stop` in the same checkout. It does not start at login. To uninstall, switch away, stop the assistant, remove Wisp from your keyboard input sources, and remove only `~/Library/Input Methods/WordHintIME.app`.

## Draft history and performance

Draft history is **off by default**. To save drafts for one run, start the assistant with `./wisp start-ime --send-to-pi --history`. A yellow dot on the suggestion panel indicates recording. Switch input sources to pause, or run `./wisp stop` to stop. Restart without `--history` for hints alone.

With Wisp selected, pressing **Return or keypad Enter** after editing saves one copy of the eligible draft as it was just before the keypress. Original mistakes are preserved for review. Wisp keeps the latest draft in memory while you edit. Typing, pausing, pressing Tab, pressing Shift+Return or leaving the field does not write a history entry.

Plain Return counts even when it inserts a newline. Clicking Send or using a modified shortcut does not trigger a save. An entry cannot confirm delivery. It may include text already in the field. Wisp skips entries when it cannot verify the editor or the final draft. Saving never replays history to Pi. When upgrading, update both the helper and installed input source with `make` and `make install-ime`, then relaunch the input source.

| Command | Result |
| --- | --- |
| `./wisp history` | Print the last 20 Enter records. This exposes private text in terminal scrollback. |
| `./wisp history --all` | Print all retained Enter records for review. |
| `./wisp history --legacy` | Show older per-edit snapshots separately. |
| `./wisp stats` | Group request outcomes and p50/p95 timings by requested model, task, and settings. |
| `./wisp logs` | Print the last 20 request events, including retries, timeouts, cancellations, and result counts. |
| `./wisp history --clear` | Erase all retained drafts, including older snapshots. Recording continues if enabled. |
| `./wisp logs --clear` | Erase runtime records and reset statistics. |

Use `logs --all` to see every retained request. Drafts and timing data are separate, unencrypted JSON Lines files under `~/Library/Application Support/Wisp/`, restricted to your macOS account. Each keeps up to two 8 MiB files. Stopping or uninstalling leaves these files in place. Clear them separately if desired.

Both modes log request metadata automatically. The runtime log excludes drafts, prompts, responses, and app names. **Request** measures one Pi attempt. In input-source mode, **Total** measures from Tab and includes the caret wait and any retry. Percentiles include valid responses with zero suggestions. Failures and cancellations are counted separately. Evaluate the quality of suggestions separately from their speed.

To compare settings, stop Wisp and restart with different options. For example, `./wisp start-ime --send-to-pi --model deepseek-flash --timeout-ms 2800` sets a 2.8-second timeout for each word request. Older launch scripts may still supply `--pause-ms`, which has no effect. Use a DeepSeek model ID available to Pi. Grammar keeps its 16-second timeout. Run `./wisp --help` for supported ranges.

## What Wisp can see

- With Wisp selected, the assistant [recognizes editors automatically](Sources/EditorSupport.swift). New apps need no registration. Standard multiline editors, clearly identified single-line composers and closed chat combo boxes can qualify. Ordinary form fields, open pickers and unsupported controls keep their usual Tab behavior.
- The assistant uses macOS Accessibility to verify focus, editability, selection and length. It requests only [bounded ranges](Sources/Focus.swift) of plain or attributed text. If only the caret geometry is missing, Tab can ask InputMethodKit for the process ID, insertion offset and rectangle. The assistant checks them against the current editor again. The input method passes no key codes or draft text to the assistant.
- **OpenCode Desktop** exposes the chat prompt as a combo box with the identifier `prompt` in version 2.6.4. Use Tab after an English prefix, a pinyin clue with an apostrophe, or a space for sentence review. An empty prompt, the `/` command menu, the `@` file picker and `!` shell mode keep their native Tab behavior.
- In OpenCode, recognized Electron and Chromium apps, and certain rich text editors, Wisp filters plain Tab only within the process that owns the verified editor while Wisp is selected. It checks focus again on Tab and leaves modified shortcuts to the app. It never reads event characters or stores key codes. Leaving the editor or switching input sources removes the filter.
- Codex, Grok Bot, Grok Build and other apps using ProseMirror can recreate an editor as a chat loads. After Tab, Wisp temporarily keeps the eligible text in memory for a local comparison. It can reconnect once within 0.8 seconds of the request if the window, control type, bounds, caret position and full text match. Switching input sources pauses hints. Check with `./wisp status`.
- The input-source mode skips oversized fields and requires a verified line range in the Notion desktop app. It skips recognized terminals, password managers and remote desktop apps, along with password, search, address, and embedded terminal controls. Mislabelled fields and sensitive prose can evade these checks. Wisp never reads the clipboard. When enabled, history uses the same eligibility checks in newly detected editors and saves locally only on plain Enter.
- [Pi requests](Sources/Pi.swift) run in a fresh temporary directory with tools, extensions, MCP, context files, and session saving disabled. Text goes over standard input. Inference still uses the network. Stopping Wisp cannot retract requests already sent.
- Some web and desktop editors expose incomplete accessibility data. Wisp may skip a hint if it cannot verify the field or caret. Wisp verifies the field immediately on Tab. Network and editor delays can push total latency past two seconds. Model answers can be wrong or empty.

The legacy `./wisp start --send-to-pi` command keeps its original app list and runs a separate, word-only overlay. It sends a limited sentence fragment and **does not pause when you switch input sources**. Stop it with `./wisp stop` before using the input-source mode.

## Development

Run `make test` for offline checks of editor detection, sensitive controls, caret fallback and hint behavior. With existing Accessibility access, `make test-ime-compat` also checks a windowless AppKit editor in a separate process and sends synthetic Tab messages through an isolated local port. It leaves the running assistant and input source alone.

The GUI tests below use synthetic text. `test-ime-tab` and `test-ime-discovery` use offline replies. The other commands call the live model. Stop the assistant first and keep the Mac unlocked. These tests temporarily focus dedicated windows and restore the original input source.

| Command | What it checks |
| --- | --- |
| `make test-ime-tab` | Installed input source, real Tab presses, stable strip height and position, hints and grammar with offline replies |
| `make test-ime-discovery` | Automatic recognition of an unlisted AppKit and WebKit test app, plus real Tab and two-line caret tracking when Accessibility returns no rectangles |
| `make test-ime-live` | Native AppKit and WebKit editors, suggestions, manual grammar review, protected fields |
| `make test-ime-browser` | A local page in an isolated Google Chrome profile |
| `make test-ime-switch` | Switch between three Chrome editors without Return and check that old suggestions clear and new ones stay visible |
| `make test-ime-recovery` | Check that Tab is still required when edit signals are deliberately dropped |
| `make test-activity-live` | Plain Return, Shift+Return, immediate clearing, protected fields and live model timings with test history in memory |

For bug reports, include the app version, field type, and a **synthetic** sentence that reproduces the problem. Leave out private drafts, credentials, and screenshots of personal work.

## License

[MIT](LICENSE) · [Artwork and menu icon](Docs/WordHint-icons.md)
