# AIComposer

> **License / 许可:** Original code authored by bennix: **GPL-3.0-only**.
> Upstream and third-party material retain their original terms and notices.
> See [LICENSE](LICENSE) and [LICENSING.md](LICENSING.md) for the current licensing scope.


[English](#aicomposer-english) · [中文](#aicomposer-中文)

macOS image editor with **AI generate / edit**, forked from [robbietilton/Compositor](https://github.com/robbietilton/Compositor) and extended with [ZenMux](https://zenmux.ai).

**Landing page:** https://bennix.github.io/AIComposer/

**Download (notarized DMG):** https://github.com/bennix/AIComposer/releases/latest

**2.4.6：** 图层右键新增“智能补全该层空洞”，补全内部封闭透明区域并生成带蒙版的独立修补图层，保留原层及外部透明背景，没有空洞时不调用模型。 AI 语义分拆使用模型返回的黑白蒙版（同时兼容透明抠图），针对当前像素图层，按人物、汽车、树木、天空、路面、文字或指定部件分别创建有名称的透明图层，使用原始像素生成对象图层，按对象边界裁切并保留位置、透明范围和所属分组，未归类像素单独保留；兼容多种模型名称 JSON 格式；名称缺失或数量不匹配时使用可重命名的临时编号，避免仅因命名信息不完整而丢弃有效蒙版；支持填写拆分粒度，入口在“图层 → AI 语义分拆当前图层…”及右键菜单。多选图层后可右键“合并所选图层”，支持一步撤销。[2.4.6 更新说明](docs/release-notes-2.4.6.md)。

**2.4.1:** 新增“导出 PSD…”与“另存为 PSD…”，保留独立像素图层、分组与对齐蒙版。保留非破坏性修补、后台任务与完整离线资源。详见 [更新说明](docs/release-notes-2.4.1.md) 与 [操作实录](https://bennix.github.io/AIComposer/#demo)。

**New in 2.4.1:** Layered PSD export and Save As PSD copies, preserving pixel layers, groups and aligned masks. Non-destructive editing, background jobs and all offline resources remain included. [Watch the workflow](https://bennix.github.io/AIComposer/#demo).

---

## AIComposer 中文

AIComposer 源自开源项目 [Compositor](https://github.com/robbietilton/Compositor)（MIT，Wonder Assembly LLC）。原作是一台免费、面向合成与后期的 Photoshop 风格 Mac 编辑器。本仓库在图层工作流上加入了 AI 生图与改图，模型经 **ZenMux** 调用，并持续融合上游新功能。

### AI 能力

- 文生图，结果落在新图层
- 选区填充、去物体、去字迹：原图、选区蒙版、提示词一并发送，结果进入带可编辑羽化蒙版的新修补图层，保留原图
- 生成式扩图、替换天空、风格重绘
- 设置中保存 ZenMux API Key（本机加密）。支持 GPT Image、Qwen Image、Gemini Image
- 界面：简体中文 / English / 日本語 / 繁體中文 / 한국어

### 已融合的上游能力（Compositor 1.2.1）

- PSD 导入、相机 RAW 显影、文字工具
- 标尺 / 参考线 / 网格与吸附、中键平移
- 图层 Outer Glow 等效果、文件夹不透明度
- Magic 物体选择、画笔平滑、可重映射快捷键

### 运行

- macOS 26.5
- 从 [Releases](https://github.com/bennix/AIComposer/releases/latest) 下载公证 DMG，或用 Xcode 26 打开 `Compositor.xcodeproj`

### 致谢与许可

- 上游：[robbietilton/Compositor](https://github.com/robbietilton/Compositor)
- 模型网关：[ZenMux](https://zenmux.ai)
- 本仓库 bennix 原创代码采用 [GPL-3.0-only](LICENSE)，详见 [许可说明](LICENSING.md)。上游 Compositor 代码仍遵循 MIT，原始许可和版权声明保存在 [LICENSES/previous-root-LICENSE.txt](LICENSES/previous-root-LICENSE.txt)。

---

## AIComposer English

AIComposer is an AI-enhanced fork of [Compositor](https://github.com/robbietilton/Compositor) (MIT, Wonder Assembly LLC). The original app is a free Photoshop-style Mac editor for compositing and finishing. This repository adds generate/edit on that layer workflow, routed through **ZenMux**, and tracks upstream features.

### AI features

- Text-to-image onto a new layer
- Selection fill, object removal, handwriting removal: photo + mask + prompt in one request, returned on a new repair layer with an editable feathered mask; the original remains intact
- Generative expand, sky replacement, restyle
- ZenMux API key stored encrypted on this Mac. Models: GPT Image, Qwen Image, Gemini Image
- UI: zh-Hans / English / Japanese / zh-Hant / Korean

### Merged from upstream Compositor 1.2.1

- PSD import, camera RAW develop, Type tool
- Rulers / guides / grid and snap, middle-click pan
- Outer Glow and other layer effects, folder opacity
- Magic Object selection, brush smoothing, remappable shortcuts

### Run

- macOS 26.5
- Download the notarized DMG from [Releases](https://github.com/bennix/AIComposer/releases/latest), or open `Compositor.xcodeproj` in Xcode 26

### Credit and license

- Upstream: [robbietilton/Compositor](https://github.com/robbietilton/Compositor)
- Gateway: [ZenMux](https://zenmux.ai)
- Original code authored by bennix is licensed under [GPL-3.0-only](LICENSE); see [LICENSING.md](LICENSING.md). Upstream Compositor code retains its MIT license and copyright notice in [LICENSES/previous-root-LICENSE.txt](LICENSES/previous-root-LICENSE.txt).

### Dual Licensing

- **Open Source**: Original code authored by Xu Zhiping (bennix) is licensed under **GNU General Public License v3.0 only (GPL-3.0-only)** for personal, academic, open-source, and commercial usage, subject to the applicable GPL terms. See [LICENSE](LICENSE) and [LICENSING.md](LICENSING.md).
- **Commercial License**: For enterprise deployment, SaaS embedding, or proprietary integration where you seek permission beyond the GPL terms for code Xu Zhiping has the right to license, please contact [macdevsh@gmail.com](mailto:macdevsh@gmail.com) to discuss a separate commercial license agreement.

The GPL permits commercial use; enterprise or SaaS use alone does not require a commercial license. A separate commercial agreement applies only when agreed in writing and only to rights the licensor controls. Upstream and third-party code, dependencies, assets, and separately licensed directories retain their own terms; this offer does not grant proprietary rights to them or waive their requirements.


## Releasing

`scripts/release.sh` archives a Developer ID build, notarizes it, and writes `dist/Compositor-<version>.dmg`. Then `scripts/publish.sh` creates the GitHub Release on [bennix/AIComposer](https://github.com/bennix/AIComposer) and updates the Sparkle feed at `https://bennix.github.io/AIComposer/appcast-v2.xml`. In-app updates use that feed, not the upstream Compositor appcast. Certificates and notary credentials stay out of this repository.

## 引导式创作与风格图谱

AI 生图与风格重绘等面板现支持四步创作引导，包含 Vibe Shot Club 公开的 30 条风格预览、分类搜索、来源引用和授权 JSON 导入。另内置 OpenNana 链接所选的 5,424 条付费案例公开索引及基于样图归纳的 24 类画面配方，融入画面语言选择与提示词组合；不包含锁定原文。支持最多 5 张文件或粘贴参考图，缩略图可删除，提示词编号同步更新，图片随生成请求发送。人物创作支持 1–5 人，接入 BodyFactory 的 IK 人偶编辑、22 种姿态、关节限位和自动落地，可叠加按人物指定的换脸、换衣及换场景；身份脸图与服饰、场景、姿态分别映射。站点其余会员风格未导入。使用方式与互联网/X 扩展调研见 [风格图谱说明](docs/style-atlas.md)。

### 2.x 更新通道

2.x 使用独立的 `appcast-v2.xml` 与 Sparkle 更新签名。从 1.x 升级请手动下载安装公证 DMG；2.x 后续更新使用新通道。签名私钥在本机钥匙串的 `aicomposer` 账户下，发布时须使用同一密钥。

### Open Image Prompts 双 Skill 创作流

引导式创作现整合 `img-gen-taste` 的 39 张风格卡与 `img-gen-prompts` 的全量 23,196 条原始文本、38,519 张图片索引。支持原生本地检索、真实参考预览、原文/译文分离、作者来源、全部图片内置离线浏览，以及基于所选参考整理中英文新提示词。详见 [完整使用与数据说明](docs/open-image-prompts.md)。

## 2.2.0 完整离线版 / Complete Offline Edition

39 张风格卡、23,196 条原始文本，以及 43,943 张内置图片（OIP 38,519 + OpenNana 5,424）。检索和浏览无需联网；AI 整理及生图仍连接设置中的模型服务。

完整公证 DMG 约 7.36GB，因 GitHub 单个发布文件小于 2GiB 的限制，使用四个分段发布。[安装与校验说明](docs/install-offline-edition.md) · [2.4.6 更新说明](docs/release-notes-2.4.6.md)。合并后与本地公证原件逐字节一致，Sparkle 会提示手动下载。

The complete notarized DMG is distributed as four verified parts. Use the download helper in the release to reconstruct it. Search and resource browsing are offline; AI operations require a model connection.

## Official distribution territory and assumption of risk

**Worldwide distribution excluding the European Economic Area (EEA).** The maintainer offers this non-commercial community release outside the EEA. The maintainer distributes this release free of charge, does not display advertisements in it, and does not collect or monetize users’ personal data in connection with its distribution. The EEA comprises the Member States of the European Union, Iceland, Liechtenstein and Norway. The maintainer does not offer official installers, system images, pre-built binaries, binary updates or support to persons located in the EEA. If you are located in the EEA, please do not download these materials from the maintainer’s official distribution channels.

**Source code and future releases.** The license accompanying each version governs that version. For any future version expressly released under separate terms excluding the EEA, persons located in the EEA must not download, clone or compile the covered source code to the extent provided by those terms and permitted by applicable law. This notice preserves rights already granted, including rights under applicable open-source and third-party licenses.

**Disclaimer and user responsibility.** To the fullest extent permitted by applicable law, the software and associated materials are provided “as is,” without warranty of any kind. Users assume the risks of their own acquisition, compilation, installation and use, and are responsible for complying with laws applicable to their conduct. Back up important data, isolate experimental workflows and verify automated output. To the fullest extent permitted by law, the maintainer disclaims liability for loss of data, damage to systems or other loss arising from such use. Mandatory statutory rights and liability that cannot lawfully be excluded remain unaffected.

## Nano Banana 3 原生智能编辑

选择 `google/gemini-nano-banana-3` 后，AI 菜单与工具箱显示智能选物、消除、替换、改色、换纹理、环境光照、透明抠图、独立图层拆分与 2K／4K／8K 放大。图层拆分直接创建原生文件夹和背景／透明前景图层，支持一步撤销。引导式创作加入有来源的长卷、人像、微缩与四格叙事起点。参见[操作与官方参考](docs/nano-banana-3.md)。


### PSD export / Photoshop handoff

Use **File → Export PSD…** or **File → Save As PSD…** to save a Photoshop copy. RGB8 PSD files include a merged preview and preserve pixel layers, Unicode names, groups, off-canvas positions, visibility, opacity, blend modes, and aligned pixel masks. Text, vector shapes, effects, and transformed masks are rasterized into their individual pixel layers.

For dependent clipping, adjustment layers, or masked groups, export includes a visible compatibility composite plus hidden source pixel layers. The save panel explains this conversion. Keep a `.comp` project for full native editability. Saving a PSD copy does not change the current project path or mark unsaved native changes as saved.
