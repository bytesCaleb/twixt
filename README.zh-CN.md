<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Twixt">
</p>

<h1 align="center">Twixt</h1>

<p align="center">
  不打扰的 Mac 翻译工具。<br>
  看外文，就在原处看懂；写母语，发出去就是对方的语言。
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-lightgrey">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-orange">
  <img alt="Translation: ChatGPT, DeepL or Apple" src="https://img.shields.io/badge/translation-ChatGPT%20%7C%20DeepL%20%7C%20Apple-0f2b46">
</p>

<p align="center"><a href="README.md">English</a> · <b>简体中文</b></p>

<p align="center">
  <img src="docs/images/selection.gif" width="760" alt="在英文文章里选中一句，旁边出现文A小按钮；点一下出现中文译文，标明 ChatGPT，原文在译文下面，再点单词 resilient 显示读音和释义。">
</p>

Twixt 取自英文 *betwixt*，意思是“在两者之间”。它站在你的语言和对方的语言中间：你选中的、你正在写的、你截下来的，
都在原处翻译。翻译用你的 ChatGPT 套餐或你自己的 DeepL 密钥；两者都不可用时，改用 Mac 自带的苹果翻译。

## 能做什么

### 划词翻译

在任何应用里选中文字，点旁边出现的 **文A** 按钮，或者按住 Option 右键点选区。外语会翻成你的语言，原文显示在译文下面；
点原文里的任意单词，会显示 Mac 自带词典里的读音和释义。选中的如果是你自己的语言，就翻成对方的语言。右上角的按钮可以朗读、复制。

### 输入翻译，两个方向都行

<p align="center">
  <img src="docs/images/draft.gif" width="760" alt="聊天输入框里的中文草稿，连按两下左 Control 后变成英文，光标下方出现“已替换 · ChatGPT”提示；接着英文草稿用同样的方式变回中文。">
</p>

在任何输入框里连按两下左 **Control**，微信也可以；也可以在设置里录一个你自己的快捷键：任意组合键，或者连按两下别的修饰键。整段草稿，或者你选中的那一部分，会原地换成译文。方向由 Twixt 自动判断：
写的是你的语言，就翻成对方的语言；写的已经是对方的语言，就翻回你的语言，方便你在发送前核对意思。
**恢复原文** 可以把草稿换回来，你的剪贴板也会保持原样。

### 截图翻译，译文盖在原处

<p align="center">
  <img src="docs/images/screenshot.gif" width="760" alt="用截图工具框选一张英文商品卡片，每段的中文译文按原来的字号盖在原文位置上，下方短暂显示 ChatGPT。">
</p>

按 **Control-Option-S** 框选一块区域，每一段的译文会画在这一段原来的位置，字号和原文一样大；按 **空格** 切回原图，
可以选中文字复制。截图工具栏还能标注（矩形、箭头、画笔、马赛克、文字）、复制、钉在屏幕上、长截图和提取全部文字。
截完右下角会留一张小预览，所有截图都保存在“记录”里。

### 用你的 ChatGPT 套餐

<p align="center">
  <img src="docs/images/settings-chatgpt.png" width="360" alt="ChatGPT 设置：登录的账号、正在使用 ChatGPT 套餐、“用 ChatGPT 翻译”已打开、模型 GPT-6.2-Sol、速度 Ultrafast、推理强度为默认的 Low，以及“管理用量”和“退出登录”。">
</p>

有 ChatGPT Plus 或 Pro 的话，在设置 → ChatGPT 里点 **使用 ChatGPT 继续**，在浏览器里允许 Twixt 使用你的套餐就行。
不需要 API key，也不用事先登记：Twixt 用 OpenAI 的 Sign in with ChatGPT 登录，第一次登录时会为你的账号登记自己。
之后翻译先交给 ChatGPT，译文会标明 ChatGPT。ChatGPT 不能翻译时（用量到了上限、没有网络），依次由 DeepL 和苹果翻译接手。

设置里列出你的套餐能用的模型，以及每个模型的速度：每个模型都有“快速”，GPT-6.2-Sol 还有“极速”。速度越快，译文出来得越快，
套餐用量也消耗得越快。**推理强度** 和 Codex 里的档位一样，从“低”到“最大”，每个模型先用它自己的默认档。推理强度越高，
译文出来得越慢，套餐用量也消耗得越多。Codex 的 Ultra 和 Persistent 是智能体任务用的模式，翻译用不上。
**管理用量** 会打开 ChatGPT 自己的用量设置。

### 自己的密钥，自己的额度

<table>
  <tr>
    <td><img src="docs/images/settings-deepl.png" width="360" alt="DeepL 设置：剩余字符圆环、两个密钥各自的剩余额度，以及最近 30 天按截图、划词、输入分类的用量图。"></td>
    <td><img src="docs/images/settings-general.png" width="360" alt="通用设置：截图快捷键、框选后直接翻译、截图预览、划词按钮、我的语言和对方的语言、备用翻译、朗读声音、记录和界面语言。"></td>
  </tr>
</table>

DeepL 密钥想加几个就加几个，可以一次粘贴多个。它们按顺序使用；某个密钥额度用完或被拒绝，会先停用一天，由下一个接上。
设置里能看到还剩多少额度、每天翻译了多少。一个密钥都没有？在 macOS 26 上会改用苹果的本机翻译，结果会标明“系统翻译”。

## 安装

打开“终端”，运行：

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"
```

它会在你的 Mac 上编译 Twixt，放进 ~/Applications。不需要苹果开发者账号：你的 Mac 会用它自己生成的证书给 Twixt 签名。第一次安装时：

1. 如果 macOS 提示安装“命令行开发工具”，装好后再运行一次上面的命令。
2. macOS 要求输入登录密码时输入一次。这是让你的 Mac 信任这张证书，以后更新 Twixt，已经给过的权限都会保留。
3. 在自动打开的两个系统设置页里打开 Twixt：**辅助功能**、**屏幕与系统音频录制**。

以后要更新，再运行同一条命令就行。详细步骤和写给 AI 助手的安装说明见 [INSTALL.md](INSTALL.md)。也可以直接对你的 AI 助手（Codex、Claude Code 等）说：

> 按照 https://github.com/bytesCaleb/twixt/blob/main/INSTALL.md 在这台 Mac 上安装 Twixt

系统要求：macOS 14 或更高；苹果的备用翻译需要 macOS 26。

## 日常使用

| 想要 | 操作 |
| --- | --- |
| 翻译选中的文字 | 点旁边的 **文A**，或者按住 Option 右键点选区 |
| 查一个单词 | 在译文下方的原文里点这个词 |
| 翻译正在写的草稿 | 在输入框里连按两下左 **Control**（先选中一部分，就只翻这一部分；可以在设置里改快捷键） |
| 撤销草稿翻译 | **恢复原文**，在光标旁的提示里或菜单栏里 |
| 截图 | **Control-Option-S**（可以在设置里改） |
| 截图译文和原图之间切换 | **空格** |
| 关掉 Twixt 显示的内容 | **Esc** |

支持的语言：DeepL 能翻译的全部语言，从亚齐语到祖鲁语，一百多种。在设置里选好“我的语言”和“对方的语言”，可以用中文名、英文名、语言自己的写法、拼音或语言代码搜索。界面有中文和英文。

### 链接

可以接到快捷指令、Raycast、PopClip 等工具里：

- `twixt://translate?text=…`：在鼠标旁翻译这段文字；不带 `text` 时翻译剪贴板里的文字。
- `twixt://translate?copy=1`：同时把剪贴板里的文字换成译文。链接自带的 `text` 永远不会被复制，网页没法借此往你的剪贴板里塞内容。
- `twixt://screenshot`、`twixt://history`、`twixt://settings`。

## 隐私

- 要翻译的文字用你自己的密钥发给 DeepL（api.deepl.com，免费密钥用 api-free.deepl.com），或者用苹果翻译在本机完成。打开设置时，Twixt 还会向 DeepL 查一次它支持哪些语言，一周最多一次。登录 ChatGPT 后，文字会先发给 OpenAI（api.openai.com），请求不会被保存；登录本身在浏览器里通过 auth.openai.com 完成。Twixt 不连接任何其他地方。
- 截图里的文字在本机识别。词典释义和朗读用的是 macOS 自带的词典和声音。
- DeepL 密钥、ChatGPT 登录信息、语言设置和记录保存在 ~/Library/Application Support/Twixt，只有你能读；记录保留多久由你在设置里决定。退出 ChatGPT 登录时，OpenAI 那边的会话也会一起结束。
  ~/Library/Logs/Twixt.log 里只记时间、字数和结果，不记文字内容。
- 只有在你要求翻译时，Twixt 才读取输入框或选中的文字，而且从不读取密码框。有些应用不对外显示选中的文字，Twixt 会替你按一下 Command-C 读取，读完把剪贴板恢复原样。

## 常见问题

<details>
<summary><b>为什么没有安装包可以下载？</b></summary>

App Store 以外的应用，要有付费的苹果开发者账号签名，打开时才不会弹警告。Twixt 改为在你自己的 Mac 上编译，
用在本机生成的证书签名；你输入一次密码后，macOS 就信任这张证书。安装器一条命令全部做完，更新也一样。
</details>

<details>
<summary><b>为什么需要“辅助功能”和“屏幕录制”权限？</b></summary>

“辅助功能”让 Twixt 能看到你选中的文字和正在输入的文本框，并替换草稿；“屏幕录制”用于截图。两项权限都由 macOS 自己询问。Twixt 不会自己改动隐私设置；唯一能做的，是在你点“重新请求”（见下一条）时清掉它自己那一项屏幕录制设置。
</details>

<details>
<summary><b>系统设置里 Twixt 的屏幕录制已经打开，截图却还是不能用</b></summary>

macOS 只会询问一次屏幕录制权限。之后它为某个应用记下的设置可能失效，比如应用重新编译以后，看起来是打开的，实际却不起作用。再按一次截图快捷键，或者在 Twixt 的菜单里点 **允许屏幕录制…**（只有截图不能用时才会出现），然后点 **重新请求**。Twixt 会清掉它自己那一项设置，macOS 会重新询问：把 Twixt 打开，再点 **退出并重新打开**。也可以在“终端”里运行 `tccutil reset ScreenCapture io.github.bytescaleb.twixt`，再按截图快捷键。
</details>

<details>
<summary><b>一定要有 DeepL 密钥吗？</b></summary>

不一定。有 ChatGPT Plus 或 Pro 的话，可以改为登录 ChatGPT（设置 → ChatGPT）。DeepL 的免费 API 密钥每月有 50 万字符。两者都没有时，macOS 26 会在下载好语言后改用苹果的本机翻译（设置里的“备用翻译”）。
</details>

<details>
<summary><b>用 ChatGPT 需要 API key 吗？</b></summary>

不需要。Twixt 用的是 OpenAI 给开源应用的 Sign in with ChatGPT：你在浏览器里登录并允许 Twixt 使用你的套餐，翻译算在你的 ChatGPT 套餐用量里。Plus 的用量和其他使用你套餐的应用共用。在 ChatGPT 的用量设置里可以查看、限制用量，或者断开 Twixt。
</details>

<details>
<summary><b>输入翻译在哪些应用里能用？</b></summary>

大多数都能用：Mac 原生应用、浏览器、Electron 应用，还有微信。微信的输入框不对外显示文字，Twixt 为它单独做了处理。如果某个输入框没法安全替换，Twixt 会把译文复制到剪贴板，并告诉你。
</details>

## 卸载

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/uninstall.sh)" twixt
```

在 `twixt` 后面加上 `--all`，会连 DeepL 密钥、ChatGPT 登录信息和签名证书一起删除。

## 致谢

截图工具来自 [SnipSnap](https://github.com/iskf/SnipSnap)（MIT 许可证），改动记录在 SnipSnap/UPSTREAM。SnipSnap 自带的菜单栏图标、设置窗口、全局快捷键、
自动更新、输入翻译和截图记录都没有编进 Twixt；它的几个翻译服务（谷歌、MyMemory、DeepL 和 AI 服务）的代码还在源码里，但入口都被 Twixt 换成了自己的，所以永远不会被调用。

## 许可证

MIT，见 [LICENSE](LICENSE)。

