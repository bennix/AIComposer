# AIComposer 2.4.0 — 非破坏性编辑与后台创作

2026-12-10 · Build 29 · macOS 26.5+ · Apple Silicon / Intel

- **非破坏性局部修补**：每次局部 AI 修改默认新建修补图层，保存完整生成像素并附带可编辑羽化蒙版。原图保持不变，显隐对比、画笔／橡皮细化和一步撤销均可用。
- **后台任务**：普通生成、局部编辑、智能选物和分层提交后关闭参数窗口。等待期间可切换图层与绘制下一选区；图层面板顶部可查看、取消和应用结果，最多保留四个运行中或待应用任务。
- **持续等待反馈**：底部状态栏显示淡蓝色滚动斜纹、任务数量、当前任务和等待时间。完成或取消后停止，遵循系统减少动态效果设置。
- **选区优先界面**：Nano Banana 局部编辑有选区时明确显示“使用当前选区”，物体位置说明为选填。填写修改内容后点“应用到当前选区”。
- **安全应用结果**：请求保存提交时的画面、模型和选区；结果不会覆盖后来选中的图层或选区。源图层变更或编辑事务未结束时，结果保留为待应用状态，取消不写入图层。
- 保留 Nano Banana 智能选物／消除／替换／改色／换材质、前景背景拆分、完整像素移动、跨图层转移与右键合并。
- 保留全部 39 张风格卡、23,196 条原始提示词及 43,943 张内置图片。资料检索和看图离线可用，AI 操作需要用户配置的模型服务。

扩图、整幅分辨率调整与已有文字转换仍需等待完成，避免旧快照覆盖等待期间的新编辑。

## 下载

完整包超过 GitHub 单文件限制，使用四个分段。下载并查看 `download-aicomposer.command` 后运行，它会逐段校验 SHA-256、重建完整 DMG，不会安装或启动 App。也可按 [安装说明](https://github.com/bennix/AIComposer/blob/main/docs/install-offline-edition.md) 手动合并。

## 验证

73 项相关自动化回归测试通过，随后界面修改通过 Universal Release 构建；发布前逐项验证 Developer ID、时间戳、调试权限及全部 43,943 张内置图片。实际生成效果取决于所配置的模型服务。

## English

Local AI edits create non-destructive repair layers with editable feathered masks. Generation, local edits, object selection and decomposition run as background jobs so you can keep editing. Scrolling pale blue status-bar stripes show real activity and elapsed time. Selection-first dialogs make optional target descriptions explicit. Results preserve later layer and selection choices, wait safely when edits conflict, and support cancellation and undo. All offline resources remain bundled. Canvas expansion, document resizing and live-text conversion still require waiting.

The release helper downloads verified parts and reconstructs the complete DMG without installing or launching it.

## 签名与公证 / Verification

Developer ID signed; Apple notarization **Accepted**, ticket stapled and Gatekeeper verified.

- DMG: `Compositor-2.4.0.dmg`
- Bytes: 7361115885
- SHA-256: `6f7c942c4501a23a6eba54a7a9c87776c16a6d94a0f5f1f26e5dc715ce94f9f0`
