# Bar Control 发布规则

## 版本发布的硬性要求

每次修改 `Info.plist` 的 `CFBundleShortVersionString` 后，都必须同时提交：

1. `docs/release-notes/<版本>.md`；
2. 一个同名 Git 标签，例如 `v0.40.14`；
3. GitHub Release 中的 `BarControl-<版本>.dmg` 和 `BarControl-<版本>.zip`。

GitHub Actions 的 `release.yml` 会在标签推送后自动执行公开树检查、Developer ID 签名、Apple 公证、staple、Gatekeeper 验证，并把 DMG/ZIP 附加到 Release；发布成功后还会把新版本写回 `main` 上的 `docs/updates.json`，让仍在运行旧版的客户端也能看到更新。缺少签名或公证凭据时，任务会失败而不会发布一个不能正常安装的包。

## GitHub Actions Secrets

仓库需要配置以下 Actions Secrets：

- `BARCONTROL_CERT_P12_BASE64`：Developer ID Application 证书及私钥的 base64 内容；
- `BARCONTROL_CERT_PASSWORD`：P12 密码；
- `BARCONTROL_APPLE_ID`：用于公证的 Apple 账号；
- `BARCONTROL_TEAM_ID`：开发者团队 ID；
- `BARCONTROL_APP_SPECIFIC_PASSWORD`：Apple 专用密码。

私钥只存 GitHub Actions Secrets，不写入源码、Release 说明、更新清单或应用包。

## 本机发布

已经配置本机公证资料时，使用：

```sh
BARCONTROL_NOTARY_PROFILE=barcontrol-notary \
  Apps/BarControl/scripts/publish-release.sh
```

该脚本会构建、校验、创建安装包、更新 `docs/updates.json`、推送标签并创建 Release。不要只运行 `swift build` 或 `build.command` 后把 `dist` 当作已发布版本。

## 应用内更新

「Touch Bar 设置 → 关于」会显示当前版本、最近一次检查时间和公开版本。检查器同时读取静态更新清单和 GitHub Releases Atom；清单提交滞后时仍能发现新 Release。发现带 ZIP 的版本后，关于页按钮会直接进入下载、SHA-256 校验、签名校验、替换 `/Applications/Bar Control.app` 并重新打开的流程；没有附件时只打开 Release 下载页。
