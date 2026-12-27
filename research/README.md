# 内置 Inject.dylib

`Payload/SpringBoardInjector.app/Inject.dylib` 是研究性远程加载的默认库。替换后必须
重新签名整个 IPA，确保动态库为 arm64e，且依赖在目标进程中可解析。

目标 PID 为十进制；进程名应填写 XNU `p_comm` 值，最多 16 个有效字符，不一定等于
Bundle ID。当前代码按 PID 解析后再校验这个名称，避免误选进程。

库位于注入器 App 包内，不表示目标沙盒允许读取。dlopen 返回空句柄时，需要检查目标
容器的读取权限、库架构、签名与依赖。此版本没有绕过目标沙盒，也没有提供自动进程列表。
