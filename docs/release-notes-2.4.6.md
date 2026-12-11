# AIComposer 2.4.6 — 当前图层语义分拆与稳定性修复

2026-12-11 · Build 35 · macOS 26.5+ · Apple Silicon / Intel

- **当前图层语义分拆**：选择 Nano Banana 3 后，从“图层 → AI 语义分拆当前图层…”或图层右键菜单进入。模型自行判断图中对象及粒度，可选填更细的拆分要求；分类不固定，也不限定为前景和背景。
- **保留原始像素**：兼容黑白语义蒙版与真正透明的抠图，按蒙版提取原始像素，形成按对象边界裁切的独立透明图层，保留位置、所属分组与未归类像素。分拆可一步撤销，不会用模型重绘替换原始颜色。
- **修复名称校验失败**：兼容字符串列表、对象列表、不同名称字段及分开的 JSON 块。名称缺失、无效或数量不匹配时使用可重命名的临时编号，避免仅因命名信息不完整丢弃有效结果。不会猜测名称对应关系；蒙版有效性检查仍然保留。
- **智能补全该层空洞**：图层右键菜单新增同名入口，仅在 Nano Banana 3 下显示。自动识别当前图层内部封闭的全透明区域，以该层内容推断缺失部分；不填充与图像边界连通的外部透明背景。输出带可编辑蒙版的新修补图层，保留原层、位置、分组与透明度，支持一步撤销；没有空洞时不会发送模型请求。后台等待时可继续编辑，源图层发生改变时暂停应用结果。
- **多选图层右键合并**：选中多个图层后使用“合并所选图层”，支持一步撤销。
- **诊断日志**：记录返回图片数量、解析出的名称数量和文本字节数，不记录 API Key、图片正文或提示词。
- 保留分层 PSD 导出与另存为、非破坏性修补图层及羽化蒙版、后台任务、淡蓝色滚动斜纹和选区优先编辑。
- 完整离线库包含 39 张风格卡、23,196 条原始提示词及 43,943 张参考图。检索、原文及图片浏览无需联网；AI 分拆和生成仍需已配置的模型服务。

## 下载与操作实录

完整 DMG 超过 GitHub 单文件限制，分为四段。可下载并查看 `download-aicomposer.command`，运行后逐段校验 SHA-256 并重建完整 DMG，不会安装或启动 App。详见 [安装与校验说明](https://github.com/bennix/AIComposer/blob/main/docs/install-offline-edition.md)。

[Landing Page 操作实录](https://bennix.github.io/AIComposer/#demo) 展示生图和智能选物，保留真实等待过程；现有视频未演示本次新增的语义分拆与多选合并。

## 验证

42 项相关测试通过（28 项 Nano Banana、14 项后台任务与图层右键菜单回归），包括空洞与外部透明区的区分、补全原层保护、变换与分组保留、撤销及源层更改保护，以及名称兼容、缺失名称降级、蒙版校验、原始像素分拆和编辑器入口。Universal Release 构建通过，43,943 张内置图片及全部 6 个 Mach-O 可执行文件的 Developer ID 签名验证通过。未额外调用付费模型，自动化测试使用模拟响应；实际分拆质量取决于模型输出。

## English

Nano Banana 3 can semantically decompose the current pixel layer from the Layer menu or layer context menu. The model decides the objects and granularity; optional instructions refine the split. Black-and-white masks and alpha cutouts extract original source pixels into separate native layers, preserving positions and unassigned pixels. Missing or incompatible name metadata now uses editable temporary labels rather than failing an otherwise valid result. Multi-select context-menu merging and one-step undo are included.

Smart Fill Layer Holes in the layer context menu detects enclosed zero-alpha holes, preserves exterior transparency and inserts a new masked repair layer with one-step undo. It makes no model request when there are no holes.

All offline references, layered PSD export, non-destructive repair layers, background tasks and the existing workflow recording remain available. AI operations require a model connection. Automated tests use simulated responses; no additional paid model request was made for verification.
