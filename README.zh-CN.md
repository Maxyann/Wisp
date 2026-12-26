<p align="center">
  <img src="InputMethod/Icons/WordHint.png" width="104" alt="Wisp">
</p>

<h1 align="center">Wisp</h1>
<p align="center">写英文时，按 Tab 找词或检查当前句子。</p>
<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="LICENSE">MIT</a></p>

Wisp 是一款 macOS 英文输入法。平时光标旁只有图标和记录状态，灰点表示关闭，黄点表示开启。**单独按 Tab** 才会请求提示。候选词横向展开，提示条高度不变。继续编辑就收起结果。Wisp 不会替你插入候选、改写原文或发送消息。

<p align="center"><img src="Docs/status.png" height="30" alt="记录已关闭">　<img src="Docs/status-recording.png" height="30" alt="记录已开启">　<img src="Docs/words.png" height="30" alt="在 opti 后按 Tab 查看英文候选"></p>

> **使用前请注意**
>
> 提示依赖联网推理。选中 Wisp 并按 Tab 后，单词提示可能把**当前输入框内符合条件的完整草稿**（最多 2,048 个 UTF-16 单元）作为上下文，通过本机 Pi CLI 发给 DeepSeek。语法检查只发送当前句。打字和停顿不会触发推理。请求可能涉及隐私，也可能产生费用。输入敏感内容前，请切换输入法或关闭助手。

## 试一试

新建空白的「文本编辑」文档。输入下面的内容，把光标留在末尾，再按一次 Tab。

| 按 Tab 前的内容 | 可能看到的提示 |
| --- | --- |
| `I want to opti` | **optimize** |
| `The first opti` | **option** |
| `We need to youhua'` | **optimize**（优化） |
| `I feel 生气` | **angry** |
| `At the zoo we saw big cats. I saw a shizi'` | **lion**（狮子） |
| `She go home.` 后加一个空格 | **She go → She goes**，点开看中文解释 |

- **英文词首**至少两个字母，候选必须以它开头，最多四个。没有单引号时，字母按英文词首处理。
- **拼音**连写，不加声调，紧跟一个单引号 `'`。也支持系统自动替换的弯单引号 `‘`、`’`。分号不会切换到拼音。单引号留在原文里，不算入拼音。
- **空格**后按 Tab 检查当前整句的语法和用法。光标在句中时会包含后半句，在句末标点后的空格处会检查刚写完的句子。点一行看简短中文解释，点「收起」回到状态栏。
- Wisp 接受提示请求时，Tab 不会插入制表符或切换输入框。Shift+Tab 等组合键保留原用途。

<p align="center"><img src="Docs/pinyin.png" height="30" alt="在 youhua' 后按 Tab 显示拼音候选 optimize"></p>

<details>
<summary>查看一个句子中六处错误的独立建议</summary>

<img src="Docs/grammar.png" width="528" alt="六条语法建议，第一条展开说明 she go 为什么应改成 she goes">

</details>

## 构建与安装

项目以源码形式发布。需要 Mac 和 Apple 命令行开发工具，包括 Swift、Make 和 macOS SDK。编译和离线测试无需模型账号。

```sh
git clone https://github.com/Maxyann/Wisp.git
cd Wisp
make
make test
```

在线提示要求 Node 位于 `/opt/homebrew/bin/node`，[Pi 编程助手](https://github.com/earendil-works/pi/tree/main/packages/coding-agent) 位于 `/opt/homebrew/bin/pi`。已在 Apple 芯片 Mac 上使用 Pi 1.11.0 和 Node 26.8.1 测试。其他安装路径需要相应调整 [Pi.swift](Sources/Pi.swift) 和 [Command.swift](Sources/Command.swift)。

1. 确认 [Pi 可以访问 DeepSeek](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/providers.md)。Wisp 通过 Pi 已有的配置使用 `deepseek-flash`。可选的 `make test-ime-model` 会联网发送固定合成样本来测试模型。
2. 在项目目录执行 `make install-ime`。它会把本地签名的输入法安装到 `~/Library/Input Methods/WordHintIME.app` 并请求注册。若 macOS 弹出提示，请在键盘设置中允许启用 Wisp。用 `.build/register --status` 核对状态。
3. 启动助手的应用（例如「终端」）需要「系统设置 → 隐私与安全性 → 辅助功能」权限。缺少权限时助手会退出。
4. 在项目目录启动助手，然后在 macOS 输入法菜单里选择 **Wisp**。

```sh
./wisp start-ime --send-to-pi
./wisp status
```

切换到其他输入法即可暂停提示。在同一项目目录执行 `./wisp stop` 关闭助手。助手不会开机自启。需要卸载时，先切换到其他输入法并停止助手，再从键盘输入源中移除 Wisp，最后只删除 `~/Library/Input Methods/WordHintIME.app`。

## 草稿历史与运行性能

草稿历史**默认关闭**。用 `./wisp start-ime --send-to-pi --history` 启动即可为本次运行开启记录。浮窗上的黄点表示已启用记录。切换输入法可暂停，`./wisp stop` 可停止助手。下次启动时不加 `--history` 即可关闭记录。

选中 Wisp 并编辑后，**单独按回车或数字键盘 Enter** 时，助手才会保存一份按键前符合条件的原文。原文中的语法错误会保留，方便复习。编辑过程中只在内存中保留当前草稿。打字、停顿、按 Tab、按 Shift+回车或离开输入框都不会写入历史。

即使普通回车只用于换行，也会触发记录。点击发送或使用组合键不会触发记录。记录不能证明消息已发送，可能包含输入框中原有的文字。无法核实输入框或最终草稿时会跳过。历史不会回传给 Pi。升级时请用 `make` 和 `make install-ime` 同时更新助手和输入法，再重新启动输入法进程。

| 命令 | 用途 |
| --- | --- |
| `./wisp history` | 显示最近 20 条回车记录。注意文字会出现在终端滚动记录中。 |
| `./wisp history --all` | 查看所有保留的回车记录，方便复习。 |
| `./wisp history --legacy` | 单独查看旧版保存的编辑过程。 |
| `./wisp stats` | 按请求的模型、任务和配置统计结果、耗时中位数及第 95 百分位数。 |
| `./wisp logs` | 查看最近 20 次模型请求的耗时、结果数量、重试、取消和超时等事件。 |
| `./wisp history --clear` | 清除所有草稿，包括旧版记录。当前已开启的记录会继续运行。 |
| `./wisp logs --clear` | 清除运行日志和统计。 |

用 `./wisp logs --all` 可查看全部保留的请求记录。两类记录分开保存在 `~/Library/Application Support/Wisp/`，采用未加密的 JSON Lines 格式，文件权限仅限当前 macOS 用户。每类最多保留两个 8 MiB 文件。停止或卸载助手会保留文件，可分别清除。

两种模式都会记录请求性能。运行日志不含草稿、提示词、模型回答或应用名称。`request` 是单次 Pi 请求耗时，输入法模式下，`total` 从按 Tab 开始，包含等待光标和重试。耗时百分位统计包含有效空结果，失败和取消单独计数。统计反映速度和可用性，语言质量需另外评估。

要对比设置，先停止助手，再用新参数启动。例如 `./wisp start-ime --send-to-pi --model deepseek-flash --timeout-ms 2800` 将单词提示的单次超时设为 2.8 秒。旧启动脚本的 `--pause-ms` 参数不再生效。模型需使用 Pi 可用的 DeepSeek 型号。语法检查的超时仍为 16 秒。用 `./wisp --help` 查看参数范围。

## 能读到什么

- 选中 Wisp 后，助手会[自动识别当前输入框](Sources/EditorSupport.swift)。新应用无需逐个登记。常规多行编辑器、有明确聊天用途的单行输入框和已收起的聊天组合框可以使用。普通表单、展开的选择菜单和无法核实的编辑器保留原来的 Tab 操作。
- 助手通过 macOS 辅助功能核实焦点、可编辑状态、选区和长度，只按[已核实的范围](Sources/Focus.swift)读取纯文本或富文本中的文字。若只缺光标位置，按 Tab 时输入法可通过 InputMethodKit 提供进程号、插入位置和光标矩形。助手会再次比对输入框和位置。输入法不向助手传递键码或草稿。
- **OpenCode 桌面版**支持聊天输入框。2.6.4 将它标记为名为 `prompt` 的组合框。输入英文前缀、带单引号的拼音或句末空格后按 Tab 即可。空框、`/` 命令菜单、`@` 文件选择和 `!` 终端模式保留原有 Tab 行为。
- 在 OpenCode、可识别的 Electron 和 Chromium 应用以及部分富文本编辑器中，Wisp 只在已核实输入框所在的进程内过滤单独的 Tab。按键时会重新检查焦点，组合键仍由应用处理。助手不读取按键字符，也不记录键码。离开输入框或切换输入法会解除过滤。
- Codex、Grok Bot、Grok Build 和其他使用 ProseMirror 的应用可能在加载对话时重建编辑器。为恢复未完成的提示，按 Tab 后 Wisp 会在本机内存中暂存合格编辑器的文字。请求开始后 0.8 秒内最多尝试恢复一次，要求窗口、控件类型、位置大小、光标和全文均匹配。切换输入法后提示会暂停，可用 `./wisp status` 检查。
- 输入法模式跳过超长输入框。Notion 桌面端仅取范围可验证的当前行。Wisp 跳过已识别的终端、密码管理器和远程桌面应用，以及密码、搜索、地址栏和内嵌终端控件。标签不准确的控件或普通文字中的隐私信息仍可能漏过过滤。Wisp 不读剪贴板。启用草稿记录后，新识别的输入框也遵循同样的筛选规则，只有普通回车才会写入本机历史。
- [Pi 请求](Sources/Pi.swift)在独立临时目录中运行，禁用工具、扩展、MCP、上下文文件和会话保存。文字通过标准输入传递。模型推理仍需联网，已发出的请求无法撤回。
- 部分网页和应用不能提供完整的输入框或光标信息，Wisp 可能跳过提示。按 Tab 后立即检查输入框，网络和光标定位延迟都可能让总耗时超过两秒。模型也可能返回错误建议或空结果。

旧版 `./wisp start --send-to-pi` 保留原有的应用列表，只显示单词浮窗，发出有限的当前句片段，**切换输入法不会暂停旧版**。切换模式前请用 `./wisp stop` 停止当前助手。原命令 `./wordhint` 和 `./wisp` 共用同一后台。

## 开发与测试

`make test` 用合成数据离线验证输入框识别、敏感控件过滤、光标回退和提示行为。已有辅助功能权限时，还可运行 `make test-ime-compat`。它在独立进程中使用无窗口的 AppKit 文本框，通过隔离的本机端口验证 Tab 消息，无需停止助手或切换输入法。

下表中的图形界面测试使用合成文本。`test-ime-tab` 和 `test-ime-discovery` 使用离线模拟结果，其他命令调用真实在线模型。测试前请关闭后台并保持桌面解锁。测试会临时聚焦专用窗口，结束后恢复原输入源。

| 命令 | 验证范围 |
| --- | --- |
| `make test-ime-tab` | 用离线样例验证已安装的输入法、实际 Tab 按键、提示条高度和位置、候选和语法解释 |
| `make test-ime-discovery` | 用未登记的测试应用验证 AppKit 和 WebKit 输入框的自动识别，关闭辅助功能光标坐标后用真实 Tab 验证跨行定位 |
| `make test-ime-live` | AppKit 和 WebKit 输入框、候选、手动语法检查、受保护控件 |
| `make test-ime-browser` | 独立临时 Chrome 配置和本地合成页面 |
| `make test-ime-switch` | 在 Chrome 的三种输入框间连续切换，检查旧提示消失、新候选持续显示，全程不按回车 |
| `make test-ime-recovery` | 忽略编辑通知后检查首键、退格和重打，验证仍须按 Tab |
| `make test-activity-live` | 普通回车、Shift+回车、立即清空、受保护输入框和真实模型耗时，测试草稿只保存在测试进程内存中 |

反馈问题时请提供应用版本、输入框类型和一条可以复现问题的合成句子。请勿附带私人草稿、凭证或包含个人信息的截图。

## 许可证

[MIT](LICENSE) · [应用图标和菜单图标](Docs/WordHint-icons.md)
