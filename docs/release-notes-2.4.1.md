# AIComposer 2.4.1 — PSD 图层交付与真实操作展示

2026-12-11 · Build 30 · macOS 26.5+ · Apple Silicon / Intel

- **导出 PSD / 另存为 PSD**：文件菜单新增两个命令，生成带合成预览的 RGB 8 位 Photoshop 副本。保留像素图层、分组、Unicode 名称、画布外位置、显隐、透明度、混合模式及对齐像素蒙版。
- **明确转换边界**：文字、形状、效果及变换后的蒙版栅格化到各自像素图层。复杂调整、剪贴和带蒙版分组输出可见合成图与隐藏源像素图层；保存窗口提前说明。请保留 `.comp` 工程以继续完整原生编辑。
- **原工程继续编辑**：PSD 副本不会改变工程保存路径，也不会把未保存的原生修改标为已保存。
- **真实操作实录**：[Landing Page](https://bennix.github.io/AIComposer/#demo) 加入约 3 分 28 秒的生图与智能选物录屏，保留真实等待，支持播放、进度拖动和全屏。录屏并非 PSD 操作演示。
- 保留非破坏性局部修补与羽化蒙版、后台 AI 任务、淡蓝色滚动斜纹、选区优先编辑，以及 Nano Banana 选物、消除、替换、改色、换材质与前景背景拆分。
- 完整离线库保留 39 张风格卡、23,196 条原始提示词及 43,943 张图片。检索和看图离线可用；AI 生成与编辑需要已配置的模型服务。

## 下载

完整包超过 GitHub 单文件限制，使用四个分段。下载并查看 `download-aicomposer.command` 后运行，它会逐段校验 SHA-256、重建完整 DMG，不会安装或启动 App。也可按 [安装说明](https://github.com/bennix/AIComposer/blob/main/docs/install-offline-edition.md) 手动合并。

## 验证

22 项 PSD 自动化测试通过，并使用独立的 psd-tools 读取验证图层、Unicode 名称、透明像素、画布外位置、分组和蒙版。Universal Release 构建成功；全部 43,943 张内置图片和 6 个可执行文件的 Developer ID 签名均验证通过。

## English

Export layered RGB8 Photoshop copies from File → Export PSD… or Save As PSD…. Pixel layers, groups, Unicode names, off-canvas positions, visibility, opacity, blend modes and aligned masks are preserved. Text, shapes, effects and transformed masks are rasterized. Dependent adjustment/clipping stacks and masked groups use a visible compatibility composite plus hidden source pixel layers; the save panel explains the conversion. Keep a `.comp` project for full native editability. A PSD copy does not change the native project path or saved state.

The landing page now includes a complete generation and object-selection screen recording with native video controls and fullscreen playback. All offline reference resources remain bundled.

## 签名与公证 / Verification

Developer ID signed; Apple notarization **Accepted**, ticket stapled and validated for the DMG and standalone App.

- Notarization submission: `3dd617ff-82f2-4092-aa0b-3bf01011c5e1`
- DMG: `Compositor-2.4.1.dmg`
- Bytes: 7366926472
- SHA-256: `1180830fc6f86b18f4b6dbe7ddb0acf95f12db287c49e2e4049b1feafea0a491`
