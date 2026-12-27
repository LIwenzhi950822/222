# SB Injector（Terminus SpringBoard 注入演示）

基于 [Revealer-team/Terminus](https://github.com/Revealer-team/Terminus) 自带的
SpringBoard RemoteCall Demo 封装的独立 App 源码。点击“开始注入”后，App 会执行原项目的
设备检查、KASLR 处理、KRW 初始化与 SpringBoard RemoteCall，并在主屏幕创建动画浮层。

**这不是通用的 SpringBoard tweak 注入器，也不是 `.dylib`、Substrate 或 ElleKit 注入。**
当前注入内容是上游 Demo 自带的浮层，不能加载任意第三方动态库。

## 仅支持以下 RemoteCall 目标

| 设备 | 机器标识 | 系统 | 构建号 |
| --- | --- | --- | --- |
| iPhone SE（第 2 代） | `iPhone12,8` | iOS 27.2.1 | `24B156` |
| iPhone 18 Pro | `iPhone19,2` | iOS 27.0.1 | `24A446` |
| iPhone Duo | `iPhone19,4` | iOS 27.1 | `24A94425` |
| iPhone Duo | `iPhone19,4` | iOS 27.1 | `24A94232` |

机型和构建号必须完全一致。Terminus KRW 虽列出其他目标，但原项目没有为这些目标提供
SpringBoard RemoteCall 路径，本 App 会拒绝执行。iOS 27.3 beta 1 已修复相关漏洞。

Duo 的 `24A94232` 适配来自上游 Terminus PR #16：它复用与 `24A94425` 相同的
XNU 布局，并在下载 KASLR 内核缓存时使用公开的 `24A94425` 镜像。首次运行请保持联网。

## 在 Mac 上构建

1. 安装支持 iOS 27 SDK 的 Xcode。
2. 打开 `demo/SpringBoardInjector.xcodeproj`。
3. 选择 **Demo target → Signing & Capabilities**，设置你自己的
   Development Team；如签名冲突，再修改 Bundle Identifier。
4. 连接受支持的真机，选择 **Demo** scheme 和该设备后运行。
5. 首次冷运行需要联网获取当前精确构建的 kernelcache；保持 App 在前台并避免锁屏。

工程使用 `arm64e`，部署目标为 iOS 27.0，不能直接用于模拟器。未提供签名 IPA：
Windows 无法完成 Xcode 构建及 Apple 开发者签名。

### 在 Mac 上直接生成未签名 IPA

在源码根目录执行：

```bash
bash tools/build_unsigned_ipa.sh
```

脚本使用 Xcode 编译，并验证主程序确实为 Mach-O，然后生成：
`build/SpringBoardInjector-unsigned.ipa`。可将输出路径作为第一个参数传入。
该 IPA 不含签名或描述文件，可再交给 Sideloadly、AltStore 等工具签名。

## 使用与恢复

- 成功后 App 自动返回主屏幕，浮层由 SpringBoard 持有。
- 重启设备即可移除浮层及本次运行状态。
- 失败或中断后请重启再试，尤其当 `Documents/bulk_session.open` 残留时。
- 日志位于 App 容器的 `Documents/SpringBoardInjector.log`；Xcode 控制台也有详细日志。
- 这类内核利用存在崩溃与不稳定风险，请仅在你自己的测试设备上运行，先备份数据。

## 定制与验证

- UI 与状态：`demo/app/content_view.swift`、`demo/app/demo_run.m`
- SpringBoard 浮层：`demo/app/remotecall.m` 和 `demo/app/remotecall/duo_milestone.m`
- 静态检查：在源码根目录运行 `python tests/audit_static.py` 和
  `python demo/tests/audit_static.py`
- 真机运行检查：`python tests/audit_static.py --auto`（会触发实际利用，谨慎使用）

上游代码、资源与 GPLv3 许可证均保留；修改位于独立交付副本，没有更改上游仓库。
