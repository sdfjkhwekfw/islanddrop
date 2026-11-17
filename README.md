# IslandDrop（岛下拉）

灵动岛下拉定位插件。需求：药丸保持小、不横向撑开，展开的通知/实时活动内容从药丸正下方下拉出现。

## 当前版本（第一版：诊断定位）

- 仅注入 SpringBoard，rootless，无面板，参数硬编码默认。
- 第一版**不改动任何原生 frame**：定时遍历 SystemAperture 窗口子树，把窗口/幕布/容器/内容候选的类名、层级、frame、尺寸、圆角、可见性写入 `/var/mobile/IslandDrop.log`。
- 私有类全部运行时探测，找不到目标视图时保持原生行为，不 hook、不改几何。
- 预留下拉重定位分支 `gXyEnableReposition`（当前 `NO`）；第二版依据真机日志确认内容候选后打开，把内容定位到药丸正下方。

## 目录

```
IslandDrop/
├── Hooks/IslandDrop.xm        # 诊断扫描 + 预留下拉重定位
├── IslandDrop.plist           # Filter: com.apple.springboard
├── IslandDrop_Build.mk         # 架构/SDK/最低版本
├── Makefile
├── control
├── build.sh
└── .github/workflows/build.yml # macOS-15 / Xcode16.4 / iPhoneOS16.5 SDK
```

## 真机验证步骤

1. 安装 deb，注销 SpringBoard/设备。
2. 让灵动岛出现静止药丸，再触发一次展开（通知/实时活动/音乐）。
3. 取回 `/var/mobile/IslandDrop.log`：
   - `[CURTAIN]` 行为黑色形变主体；
   - `[CONTENT?]` 为启发式选出的内容候选；
   - 据此确认第二版应重定位的视图类名与坐标换算方式。

## 已知边界

- 展开内容管道（SystemAperture/SceneElement/SAUIElementAssertion）是深绑私有基础设施；外观层改几何可做，深度介入内容下发风险高。
- 系统每帧按横向卡片重算几何；外部改 frame 可能被下一帧覆盖，必要时需 hook 对应布局方法（待真机日志确认符号）。
- 本地 Linux 无 Theos/SDK，未本地编译；CI 产物以 GitHub Actions 构建结果为准。
