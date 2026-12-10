# AIComposer 2.3.3 — 智能物体编辑与原生图层

2026-12-10 · Build 28 · macOS 26.5+ · Apple Silicon / Intel

- Nano Banana 3 专属选物、消除、替换、改色、换纹理、环境光照、透明抠图、前景背景分层与高清放大。仅在选择对应模型时显示专属工具。
- 选区携带原始物体像素，支持拖动及方向键；移出画布后再移回保持完整像素。修复连续操作后按钮不可用。
- 物体可移到新建或现有图层，保持位置、剪除源像素，源和目标可一步撤销。
- 图层右键菜单加入向下合并、多选合并和合并组，支持撤销。
- 支持添加与删除模型。保留全部 39 张风格卡、23,196 条原始提示词及 43,943 张内置参考图片。检索看图无需联网，AI 操作需要用户配置的模型服务。

## 下载

完整安装包超过 GitHub 单文件限制。请从本 Release 下载 `download-aicomposer.command`，查看后运行；它会下载各分段并校验 SHA-256，重建完整 DMG，不会安装或启动 App。也可按 [安装说明](https://github.com/bennix/AIComposer/blob/main/docs/install-offline-edition.md) 手动合并。

## English

Nano Banana 3 object editing, transparent extraction, foreground/background decomposition and upscaling now connect to native layers. Move selected original pixels beyond the canvas and back without clipping, transfer objects to new or existing layers, and merge layers from their context menu. Transfers and merges support undo. Repeated-action button availability is fixed. All offline resources remain bundled; AI operations require a configured model service.

Download and inspect the release helper to fetch verified parts and reconstruct the full DMG. It does not install or launch the app.

## 签名与公证 / Verification

Developer ID signed; Apple notarization **Accepted**, ticket stapled and Gatekeeper verified.

- DMG: `Compositor-2.3.3.dmg`
- Bytes: 7361929231
- SHA-256: `0cd638b0ea83fd9af014e5ea164a3a0933067e05a42da625246a5b60a0ad98cd`
