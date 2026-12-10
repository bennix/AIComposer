# Nano Banana 3 原生编辑

在 AI → Model 或 AI 设置中选择 `google/gemini-nano-banana-3`。应用自动使用 ZenMux 的 Google Vertex AI 兼容接口，菜单和左侧工具箱随模型选择显示专属操作。

## 选物与局部编辑

2.3.1 修复连续操作后的按钮刷新。魔棒默认使用“物体”模式，按 Tab 或使用顶部模式切换可返回颜色选择。本地识别优先；在采样全部可见图层、已选择 Nano Banana 3 且填写 API Key 时，识别不到的目标会使用标记点击位置的联网请求补选。Shift 添加与 Option 减选仍可使用。

- **智能选择物体**，输入物体及位置，例如“左侧的红色杯子”。模型返回保留原画布位置的 RGBA 抠图，应用将透明度转换为可继续修改、可撤销的原生像素选区，并定位承载物体的原始图层。拖动选区内部或按方向键即可移动原始像素，选区随物体移动。连续移动及撤销保留此行为。
- **智能消除、替换、改色与换纹理**，先创建或细化选区，再描述修改。改色可直接输入 HEX 色值，替换支持已有的参考图管理。没有选区时按文字定位目标，整幅编辑结果进入新图层。
- **环境光照**，指定光向、色温、强度、环境补光或气氛。更新整幅画面的阴影和反射，结果进入新图层。

局部编辑使用不透明原图、同尺寸 PNG 二值蒙版，以及 `BASE_IMAGE` / `MASK` 元数据。白色区域可编辑，黑色区域保留。上传会按官方限制缩放到 2K 范围，结果对齐回原文档，选区外由本地合成保留。消除、替换时请把物体的旧阴影与反射包含在选区内。

## 原生图层

**透明抠图**将目标物体作为透明图层加入当前文档，保留原位与原尺寸关系。

**拆分为独立图层**要求模型依次返回一张补全后的不透明背景，以及每个前景的独立透明 PNG。应用接收全部图像，校验透明度、可见内容和画布比例后，创建原生文件夹，按背景到前景的顺序排列。各层支持现有的显隐、移动、蒙版与项目保存。整次导入为一步撤销。缺少独立图像或有效透明度时显示错误，保留原文档。

**2K / 4K / 8K 放大**使用官方 `UPSCALE` 模式，上传只含图像，不混入提示词或蒙版。8K 输入不足时自动先请求 4K 中间图，再请求 8K，此流程涉及两次模型调用。结果同步调整文档与现有图层尺寸，并作为高清新图层加入，导出可使用新的文档分辨率，整次操作可撤销。

## 引导式创作

参考零度解说的案例，将叙事长卷、真实人像、微缩光影与四格叙事整理为原创可修改起点。选择起点后可继续修改主体、用途、画面语言与风格，并将 4:1、9:16、3:2 或 4:5 画幅传入生成参数。普通生成支持 1K、2K，放大通过独立操作完成。

引用链接可按需打开。场景起点、提示词结构与功能说明内置，模型编辑、抠图、分层和放大需要用户配置的模型服务。

## 参考资料

- [Google 官方提示词指南](https://cloud.google.com/blog/products/ai-machine-learning/ultimate-prompting-guide-for-nano-banana)
- [Google 开发手册](https://docs.cloud.google.com/gemini/platform/models/guides/gemini-nano-banana-3)
- [Google 二值蒙版编辑](https://docs.cloud.google.com/gemini/platform/models/capabilities/mask-edit-images)
- [Google 透明图片与图层分解](https://docs.cloud.google.com/gemini/platform/models/capabilities/transparent-images)
- [Google 高清放大](https://docs.cloud.google.com/gemini/platform/models/capabilities/upscale-images)
- [ZenMux Generate Content 接口](https://zenmux.ai/docs/api/vertexai/generate-content.html)
- [ZenMux 模型页](https://zenmux.ai/google/gemini-nano-banana-3)
- [小耳 Jane 的中文翻译与案例](https://x.com/xiaoerzhan/status/2130545891790688767)
- [零度解说的案例文章](https://www.freedidi.com/26294.html)

以官方 API 文档为参数依据，博客作为工作流与案例参考。网关实际透传能力和生成结果取决于用户配置的服务与模型响应。

## 2.3.2 像素移动与图层转移

物体移出可视区域或画布后会保留完整像素，松开鼠标后仍可重新选取并移回。顶部选区工具条和 AI → Nano Banana 3 菜单提供“将物体移动到新图层”和现有目标图层列表。转移保留画布位置、剪除源图层中的所选像素，并将源和目标的变化合并为一步撤销。图层本身与导出仍沿用文档尺寸，画布外像素保存在图层中。

## 2.3.3 图层右键合并

图层列表右键支持单层向下合并、多选合并图层，以及合并文件夹。沿用原生合成逻辑，支持撤销。该通用图层功能适用于所有模型。
