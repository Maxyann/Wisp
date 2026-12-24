<p align="center">
  <img src="InputMethod/Icons/WordHint.png" width="104" alt="Wisp">
</p>

<h1 align="center">Wisp</h1>
<p align="center">写英文时卡在一个词上，停一下，在光标旁看提示。</p>
<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="LICENSE">MIT</a></p>

Wisp 是一款 macOS 英文输入法。记得单词开头就输入前几个字母，想不起英文时可以直接打拼音，也可以用已经上屏的汉字作线索。停顿后，光标旁会出现最多四个英文候选。你自己选词和拼写，Wisp 不插入文字、不改写草稿，也不发送消息。

<p align="center"><img src="Docs/words.png" width="344" alt="输入 I want to opti 后，浮窗显示 optimize 和 optimise"></p>

> **使用前请注意**
>
> 提示依赖联网推理。启动输入法助手并选中 Wisp 后，停顿时可能把**当前输入框内符合条件的完整草稿**（最多 2,048 个 UTF-16 单元）通过本机 Pi CLI 发给 DeepSeek。内容可能涉及隐私，也可能产生费用。输入敏感内容前，请切换输入法或关闭助手。

## 试一试

新建一个空白的「文本编辑」文档。逐字输入下面任意一句，光标留在线索末尾，不要加空格。

| 输入内容 | 可能的候选 |
| --- | --- |
| `I want to opti` | **optimize** |
| `The first opti` | **option** |
| `We need to youhua` | **optimize** |
| `I feel 生气` | **angry** |
| `At the zoo we saw big cats. I saw a shizi` | **lion**（狮子） |
| `We walked through an orchard full of orange fruit. I saw a shizi` | **persimmon**（柿子） |

- **英文词首**必须完整匹配。输入 `opti` 时，候选要以 `opti` 开头，并且至少多一个字母。
- **拼** 用于切换拼音解读。拼音连写、不加声调。如果 Wisp 把拼音当成了英文词首，点一下「拼」重新推荐，再点一下恢复自动判断。
- **✓ 语法** 由你主动触发。每个错误单独列出，点一行看简短中文解释。继续编辑会让旧建议失效。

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

草稿历史**默认关闭**。用 `./wisp start-ime --send-to-pi --history` 启动即可为本次运行开启记录。浮窗上的橙点表示已启用记录。切换输入法可暂停，`./wisp stop` 可停止助手。下次启动时不加 `--history` 即可关闭记录。

选中 Wisp 后，助手会在编辑时保存符合条件的不同草稿版本。未按回车、未发送和后来删掉的内容都可能保留，输入框里已有或粘贴的文字也可能一同保存。编辑器可能合并快速变化，无法保证每个瞬间的版本都能读到，也无法据此判断是否已发送。记录无需等待模型，历史不会回传给 Pi。

| 命令 | 用途 |
| --- | --- |
| `./wisp history` | 显示最近 20 条草稿。注意文字会出现在终端滚动记录中。 |
| `./wisp stats` | 按请求的模型、任务和配置统计结果、耗时中位数及第 95 百分位数。 |
| `./wisp logs` | 查看最近 20 次模型请求的耗时、结果数量、重试、取消和超时等事件。 |
| `./wisp history --clear` | 清除保留的草稿。当前已开启的记录会继续运行。 |
| `./wisp logs --clear` | 清除运行日志和统计。 |

在 `history` 或 `logs` 后加 `--all` 可查看全部保留记录。两类记录分开保存在 `~/Library/Application Support/Wisp/`，采用未加密的 JSON Lines 格式，文件权限仅限当前 macOS 用户。每类最多保留两个 8 MiB 文件。停止或卸载助手会保留文件，可分别清除。

两种模式都会记录请求性能。运行日志不含草稿、提示词、模型回答或应用名称。`request` 是单次 Pi 请求耗时，`total` 从检测到编辑或手动操作开始，包含停顿、等待光标和重试。耗时百分位统计包含有效空结果，失败和取消单独计数。统计反映速度和可用性，语言质量需另外评估。

要对比设置，先停止助手，再用新参数启动。例如 `./wisp start-ime --send-to-pi --model deepseek-flash --pause-ms 250 --timeout-ms 2800` 将本次提示停顿改为 250 毫秒。模型需使用 Pi 可用的 DeepSeek 型号。语法检查的超时仍为 16 秒。用 `./wisp --help` 查看参数范围。

## 能读到什么

- 输入法只通知激活、编辑和隐藏，不传递按键内容或草稿。助手通过 macOS 辅助功能核对[支持的应用](Sources/Focus.swift)、当前聚焦控件和光标位置。
- 输入法模式跳过超长输入框。Notion 桌面端仅取范围可验证的当前行。已识别的密码、搜索、地址栏和终端控件会跳过。标签不准确的控件或普通文字中的隐私信息仍可能漏过过滤。Wisp 不读剪贴板。可选的草稿记录沿用同样的输入框和内容筛选规则。
- [Pi 请求](Sources/Pi.swift)在独立临时目录中运行，禁用工具、扩展、MCP、上下文文件和会话保存。文字通过标准输入传递。模型推理仍需联网，已发出的请求无法撤回。
- 部分网页和应用不能提供完整的输入框或光标信息，Wisp 可能跳过提示。通常停顿约 340 毫秒后开始请求，网络和光标定位延迟都可能让总耗时超过两秒。模型也可能返回错误建议或空结果。

旧版 `./wisp start --send-to-pi` 只显示单词浮窗，发出有限的当前句片段，**切换输入法不会暂停旧版**。切换模式前请用 `./wisp stop` 停止当前助手。原命令 `./wordhint` 和 `./wisp` 共用同一后台。

## 开发与测试

`make test` 运行离线测试。下表中的可选图形界面测试使用合成文本并调用真实在线模型。测试前请关闭后台并保持桌面解锁。测试会临时聚焦专用窗口，结束后恢复原输入源。

| 命令 | 验证范围 |
| --- | --- |
| `make test-ime-live` | AppKit 和 WebKit 输入框、候选、手动语法检查、受保护控件 |
| `make test-ime-browser` | 独立临时 Chrome 配置和本地合成页面 |
| `make test-ime-recovery` | 主动忽略输入法通知后，检查首键、退格和重打 |
| `make test-activity-live` | 未发送版本、快速回车、受保护输入框和真实模型耗时，测试草稿只保存在测试进程内存中 |

反馈问题时请提供应用版本、输入框类型和一条可以复现问题的合成句子。请勿附带私人草稿、凭证或包含个人信息的截图。

## 许可证

[MIT](LICENSE) · [应用图标和菜单图标](Docs/WordHint-icons.md)
