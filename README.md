<p align="center">
  <a href="README.en.md">English</a> · <b>简体中文</b>
</p>

<p align="center">
  <a href="../../releases/latest">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
      <img alt="Polyfork：每一个图层，AI 都能直接改。AI Native 的本地封面编辑器，原生 macOS App" src="docs/images/hero-light.png" width="100%">
    </picture>
  </a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>下载 Mac 版</b></a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="docs/COMMANDS.md">命令参考</a> ·
  <a href="docs/ARCHITECTURE.md">架构说明</a>
</p>

<p align="center">
  <a href="../../releases/latest"><img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-1F1E1B?logo=apple"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/license-Apache%202.0-3B7BF0"></a>
  <a href="../../releases/latest"><img alt="最新版本" src="https://img.shields.io/github/v/release/jeffCancns/polyfork?color=E5533B&label=release"></a>
</p>

**Polyfork 是一个 AI Native 的本地封面编辑器。** 设计稿由一个个图层组成，界面上的每一个操作都是一条命令：
你可以自己拖，也可以让 Claude Code、Codex 这样的 AI Agent 通过命令行直接改任何一个图层，两边改的是同一份文档、同一个撤销栈。

## 为什么是 Polyfork

大多数「AI 做图」是一次性生成一张图，想改一个字就得整张重来。Polyfork 反过来：

- **设计稿是图层，不是一张图。** 文字、图片、形状、背景各是一层，AI 只改你说的那一层，其余保持不变。
- **界面能做的，AI 都能做。** 拖动、对齐、换字体、换配色、导出……在界面上点的每一下，背后都是同一条命令，
  AI 通过命令行或 HTTP API 直接调用，不用去操控浏览器。
- **人和 AI 改的是同一份文档。** AI 的每一步都实时出现在你眼前；按 ⌘Z 能撤回 AI 刚做的一批改动，反过来也一样。
- **全部在本地。** 作品、素材和字体都存在你自己的 Mac 上；AI 用的是你电脑上已登录的 Claude Code、Codex 或 Gemini。
- **原生 Mac App。** SwiftUI 写的窗口、菜单、侧栏和设置，画布用同一套渲染器，所见即导出。

## 下载安装

1. 到 [Releases](../../releases/latest) 下载 `.dmg` 安装包（需要 macOS 15 或更新版本、Apple 芯片的 Mac）。
2. 打开 dmg，把 **Polyfork** 拖进「应用程序」。
3. 目前的安装包还没有经过苹果公证，第一次打开会提示「无法验证开发者」。点「完成」，然后到
   **系统设置 › 隐私与安全性**，在页面下方找到 Polyfork，点 **仍要打开** 并输入密码确认。以后正常打开即可。

## 快速开始

1. 第一次打开 App 时，按引导装好 **命令行工具** 和 **Agent skill**（点两下就好；以后也能在菜单里找到）。
2. 新开一个 Claude Code / Codex 会话，直接说：
   > 做一张小红书封面，标题是「周末去露营」，配色清新一点。
3. Agent 新建作品、排版、出图，每一步都实时出现在 Polyfork 里。接着说「标题再大一点」「把人像换一张」就行。

想让 Agent 改你正在看的那一张：点编辑器左上角的 🔗 按钮复制链接，发给 Agent，它就知道是哪个作品、哪个画板。

## 在 App 里用评论改图

不想切到终端？在画布上框选一块区域，写一句修改意见，比如「这里的字压到脸了，挪到右上角」。
Polyfork 会调用你电脑上的 AI（Codex、Claude Code 或 Gemini，在评论面板里选）去改，改完会在评论里回复你。

## 功能

| | |
|---|---|
| **平台尺寸** | 抖音、小红书（3:4 / 方图）、B 站、视频号、公众号头图、YouTube、TikTok、Instagram，也可以自定义 |
| **图层** | 文字（字体、描边、阴影、渐变、弯曲）、图片（裁剪、填充方式）、形状，编组、对齐、分布、锁定、隐藏 |
| **多画板** | 一个作品里放几版封面，一键复制画板做变体，按平台预览实际显示效果 |
| **素材库** | 人像、背景、APP Logo、装饰元素分类管理；人像可带「人物该放哪、标题该放哪」的标注，AI 照着排 |
| **模板库** | 收藏好看的封面当模板，一键套用或给 AI 参考 |
| **配色** | 从图片里解析配色并保存，一键应用到整张设计 |
| **去除背景** | macOS 自带的主体抠图，开箱即用；装了 rembg 会自动改用它，头发边缘更细 |
| **字体** | 在「设置 › 字体」里添加自己的字体，中文字体也可以 |
| **导出** | PNG / JPG，可只导出选中的图层，也可以一次导出所有画板 |
| **界面** | 中文 / English，跟随系统的浅色与深色模式 |

## 给 AI 用的接口

App 里装的 `polyfork` 命令行就是 AI 的全部工具。几个例子：

```bash
polyfork new "周末露营" --preset xhs-3-4          # 新建一个小红书 3:4 作品
polyfork lib ls -c 人像 -q "微笑 看向左边"          # 从素材库找人像
polyfork -p 周末露营 exec --file cover.json        # 一批命令排完整张图（一个撤销步骤）
polyfork -p 周末露营 render -o cover.png           # 出图看效果
polyfork -p 周末露营 render --all-boards --format jpg -o covers.zip
polyfork schema                                    # 列出全部命令和参数
```

- [命令参考](docs/COMMANDS.md)：所有命令和参数
- [HTTP API](docs/API.md)：不用命令行时直接调接口
- [架构说明](docs/ARCHITECTURE.md)：为什么这样设计、改哪里不会弄坏
- [Agent skill](skills/polyfork/SKILL.md)：教 AI 怎么用 Polyfork 做封面

## 从源码构建

需要 **Go 1.26+**、**Node 20+**、**pnpm**；构建 Mac App 另需 **Xcode 16+** 和 **xcodegen**（`brew install xcodegen`）。

```bash
./start.sh            # 构建并启动服务，浏览器打开 http://127.0.0.1:7789
./start.sh app        # 构建 Mac App → mac/build/Polyfork.app
./start.sh dmg        # 打包成 DMG → mac/build/Polyfork.dmg
./start.sh skill      # 装好 polyfork 命令，并把 skill 装给 Claude Code / Codex / Hermes
./start.sh dev        # 开发模式：Go 服务 + Vite 热更新
./start.sh test       # go vet、go test、前端类型检查和测试
```

服务端和网页编辑器也能在 Linux 上运行（只是没有原生 App）。

### 目录结构

```
cmd/        命令行和服务的入口
internal/   Go 服务端：文档模型与命令、HTTP API、存储、渲染调度、AI 改图
web/        网页编辑器（React + CanvasKit），服务端出图也用这里的渲染器
mac/        原生 macOS App（SwiftUI + WKWebView）
skills/     给 AI Agent 的 skill
docs/       命令、API、架构文档和品牌素材
tools/      辅助工具
```

## 常见问题

- **端口**：默认 7789，被占用时自动换一个空闲端口，`polyfork` 命令会自己找到。一定要用某个端口时运行
  `./start.sh --port 7790`（被占用就报错，不会换）。
- **数据存在哪**：Mac App 的作品、素材和字体在 `~/Library/Application Support/polyfork`；从源码运行时在仓库里的 `data/`（已被 git 忽略）。
  从改名前的 davinci 升级时，Polyfork 第一次打开会自动把 `~/Library/Application Support/davinci` 搬过来，作品不会丢
  （DaVinci 还开着时会先提示你退出它）。
- **中文显示不出来（Linux）**：精简的 Linux 要先装中文字体，比如 `sudo apt install fonts-noto-cjk`。
- **想要更细的抠图**：另装 [rembg](https://github.com/danielgatis/rembg) 并用 BiRefNet 作为 backend，装了就自动改用它。
  直接跟你的 Agent 说「帮我安装 rembg，并用 BiRefNet 作为 backend」即可。



## 改动包括改名、原生 macOS 客户端、新的图标等，详见 [NOTICE](NOTICE)。

本项目以 [Apache License 2.0](LICENSE) 发布。
