# GitHub 云端编译（Windows 用户）

云端只负责编译，不需要 Apple ID 或开发者证书。GitHub 免费账户可使用公开仓库的
Actions。公开仓库中的源码与构建产物可能被他人看到，不要上传证书、描述文件或密码。

## 一次操作

1. 登录 [GitHub](https://github.com/)，创建一个**空的公开仓库**，例如
   `SpringBoardInjector-build`。不要添加 README、License 或 `.gitignore`。
2. 将本项目全部文件上传并提交到该仓库根目录，确保以下路径存在：
   - `.github/workflows/build-unsigned-ipa.yml`
   - `demo/SpringBoardInjector.xcodeproj/project.pbxproj`
   - `tools/build_unsigned_ipa.sh`
3. 打开仓库 **Actions → Build unsigned IPA → Run workflow**。
4. 等待构建成功，进入该次运行，下载 `SpringBoardInjector-unsigned` Artifact。
5. Artifact 是 ZIP，里面才是 `SpringBoardInjector-unsigned.ipa`，可直接交给签名工具。

`macos-27` Runner 使用 Xcode 27.2 / iOS 27.2 SDK，编译架构为 `arm64e`，
不会进行代码签名。Artifact 默认保留 7 天；请及时下载。
