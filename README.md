<p align="center">
  <img src="InputMethod/Icons/WordHint.png" width="104" alt="Wisp">
</p>

<h1 align="center">Wisp</h1>
<p align="center">Find the English word you’re reaching for, right where you type.</p>
<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="LICENSE">MIT</a></p>

Wisp is a macOS input source for people who write in English and sometimes think in Chinese. Start a word, type its pinyin, or use Chinese characters. Pause for a moment and up to four English suggestions appear beside the cursor. You choose what to type. Wisp never inserts a suggestion, rewrites your draft, or submits a message.

<p align="center"><img src="Docs/words.png" width="344" alt="Wisp suggests optimize and optimise for I want to opti"></p>

> **Before you start**
>
> Suggestions are online. With the assistant running and Wisp selected, a typing pause can send the **entire eligible field** (up to 2,048 UTF-16 units) through your local Pi CLI to DeepSeek. This can include private text and may incur charges. Switch away from Wisp or stop the assistant before typing anything sensitive.

## Try it

Type a clue in a blank TextEdit document. Leave the cursor immediately after the clue, with no trailing space.

| What you type | A possible hint |
| --- | --- |
| `I want to opti` | **optimize** |
| `The first opti` | **option** |
| `We need to youhua` | **optimize** |
| `I feel 生气` | **angry** |
| `At the zoo we saw big cats. I saw a shizi` | **lion** |
| `We walked through an orchard full of orange fruit. I saw a shizi` | **persimmon** |

- **English prefixes** must match in full. A suggestion for `opti` must start with `opti` and add at least one letter.
- **拼** tells Wisp to interpret the current letters as pinyin when it guessed English. Click again to return to automatic detection. Use joined pinyin without tone marks.
- **✓ 语法** checks grammar on demand. Expand a row to see a short explanation in Simplified Chinese. Editing invalidates the previous suggestions.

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

Draft history is **off by default**. To save drafts for one run, start the assistant with `./wisp start-ime --send-to-pi --history`. An orange dot on the suggestion panel indicates recording. Switch input sources to pause, or run `./wisp stop` to stop. Restart without `--history` for hints alone.

While Wisp is selected, this option saves distinct snapshots of eligible edited text, including unsent drafts and versions you later delete. A snapshot may include existing or pasted text in the field. Edits can arrive faster than an editor exposes them. Wisp cannot guarantee every intermediate version or tell whether a message was sent. Local saves are independent of the model pause and never replay history to Pi.

| Command | Result |
| --- | --- |
| `./wisp history` | Print the 20 most recent saved drafts. This exposes private text in terminal scrollback. |
| `./wisp stats` | Group request outcomes and p50/p95 timings by requested model, task, and settings. |
| `./wisp logs` | Print the last 20 request events, including retries, timeouts, cancellations, and result counts. |
| `./wisp history --clear` | Erase both draft files. Recording continues if enabled. |
| `./wisp logs --clear` | Erase runtime records and reset statistics. |

Use `--all` with `history` or `logs` for all retained entries. The two streams are separate, unencrypted JSON Lines files under `~/Library/Application Support/Wisp/`, restricted to your macOS account. Each keeps up to two 8 MiB files. Stopping or uninstalling leaves these files in place. Clear them separately if desired.

Both modes log request metadata automatically. The runtime log excludes drafts, prompts, responses, and app names. **Request** measures one Pi attempt. **Total** measures from the detected edit or manual action and includes the pause, caret wait, and any retry. Percentiles include valid responses with zero suggestions. Failures and cancellations are counted separately. Evaluate the quality of suggestions separately from their speed.

To compare settings, stop Wisp and restart with different options. For example, `./wisp start-ime --send-to-pi --model deepseek-flash --pause-ms 250 --timeout-ms 2800` changes the hint pause for that run. Use a DeepSeek model ID available to Pi. Grammar keeps its 16-second timeout. Run `./wisp --help` for supported ranges.

## What Wisp can see

- The input method signals activation, editing, and dismissal. It passes no keystrokes or text to the assistant. The assistant uses macOS Accessibility to verify the focused editor and caret in [supported apps](Sources/Focus.swift).
- The input-source mode skips oversized fields and requires a verified line range in the Notion desktop app. It filters recognized password, search, address, and terminal controls. Mislabelled fields and sensitive prose can evade these checks. Wisp never reads the clipboard. Optional history uses the same eligibility checks as hints.
- [Pi requests](Sources/Pi.swift) run in a fresh temporary directory with tools, extensions, MCP, context files, and session saving disabled. Text goes over standard input. Inference still uses the network. Stopping Wisp cannot retract requests already sent.
- Some web and desktop editors expose incomplete accessibility data. Wisp may skip a hint if it cannot verify the field or caret. The pause is about 340 ms before inference. Network and editor delays can push total latency past two seconds. Model answers can be wrong or empty.

The legacy `./wisp start --send-to-pi` command runs a separate, word-only overlay. It sends a limited sentence fragment and **does not pause when you switch input sources**. Stop it with `./wisp stop` before using the input-source mode.

## Development

Run `make test` for offline checks. The optional GUI tests below use synthetic text and real model calls. Stop the assistant first and keep the Mac unlocked. These tests temporarily focus dedicated windows and restore the original input source.

| Command | What it checks |
| --- | --- |
| `make test-ime-live` | Native AppKit and WebKit editors, suggestions, manual grammar review, protected fields |
| `make test-ime-browser` | A local page in an isolated Google Chrome profile |
| `make test-ime-recovery` | First edit, deletion, and retyping with input-method signals deliberately dropped |
| `make test-activity-live` | Unsent versions, rapid Return, protected fields, and live model timings with history kept in test memory |

For bug reports, include the app version, field type, and a **synthetic** sentence that reproduces the problem. Leave out private drafts, credentials, and screenshots of personal work.

## License

[MIT](LICENSE) · [Artwork and menu icon](Docs/WordHint-icons.md)
