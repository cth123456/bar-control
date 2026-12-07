# Bar Control macOS 分发签名

Bar Control 有两种不同的构建用途，不能共用个人开发 provisioning profile。

## 个人开发安装

`./install.command` 为本机开发安装服务。若 `.signing/BarControlCloudKit.provisionprofile` 存在，它会把 CloudKit capability 和 Xcode 管理的 Mac Development profile 签入 App。这类 profile 只适用于它登记的开发设备；不能用于 GitHub 下载给其他 Mac。

没有 CloudKit entitlement 时，`CloudKitRelay` 会显示不可用并回退到本机控制，不影响 Touch Bar 主功能。

## GitHub 公共发布

`scripts/publish-release.sh` 使用 `BARCONTROL_DISTRIBUTION_BUILD=1` 调用 `build.command`。分发构建：

- 不读取 `.signing/build.env`；
- 不嵌入 `embedded.provisionprofile`；
- 不签入 iCloud/CloudKit Development entitlement；
- 只接受 `Developer ID Application` 身份；
- 使用 `BARCONTROL_NOTARY_PROFILE` 指定 Keychain 中的公证凭据名称；
- 对 App ZIP 与拖放安装 DMG 分别执行 Apple 公证和 stapling，并在上传前校验签名。

缺少 Developer ID Application 身份或公证 profile 时，发布必须停止；不能退回 Apple Development、Apple Distribution、ad-hoc 或设备绑定描述文件后仍把包标成可公开安装。

创建公证 profile 前，开发者账号需要有 Developer ID Application 证书。不要把证书私钥、API 私钥、profile 或 notary 凭据提交到仓库。
