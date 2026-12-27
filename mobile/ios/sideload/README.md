# iOS 自签名安装（未签名 IPA）

GitHub Actions 工作流 **iOS unsigned IPA** 产出未签名的 `bowel-<version>-ios-unsigned.ipa`，给你用全能签（ESign）或自己的 Apple 证书签名安装。这不是 App Store 包，也不是 Willingforce 的开发者签名。

需要 **iOS 17 或更高**、**arm64** 真机。VPN 隧道用 gomobile 链接 mihomo，模拟器跑不了。

## 1. 用 GitHub 打包

1. 打开仓库 **Actions**。若提示 Workflows aren’t being run on this fork，先到 **Settings → Actions → General** 选 **Allow all actions and reusable workflows**。
2. **Actions → iOS unsigned IPA → Run workflow**。
3. Bundle ID 保持默认 `com.willingforce.bowel`，除非你已经在 Apple Developer 里注册了自己的 App ID。
4. 打开 **Publish GitHub Release**。
5. 等 macOS 任务结束（gomobile 编隧道，大约几十分钟）。
6. 下载：
   - 这次运行的 Artifact：`ios-unsigned-ipa`
   - 或 Releases 里的 tag `ios-v<version>`

里面有：

- `bowel-<version>-ios-unsigned.ipa`
- `entitlements.plist`（主应用和隧道权限相同，全能签导入这一份即可）
- `tunnel.entitlements.plist`（需要给插件单独指定时用）
- `SHA256SUMS`

## 2. 全能签签名

1. 把 IPA 导入全能签。
2. 导入 `entitlements.plist`（主应用和 **PlugIns/PacketTunnel.appex** 都要导入这一份）。
3. 打开「同步修改扩展 Bundle ID」或等价选项：插件必须是 `主应用BundleID.tunnel`。
4. **不要改 Bundle ID**（除非打包时你已经改过）。默认必须保持：
   - App：`com.willingforce.bowel`
   - Packet Tunnel：`com.willingforce.bowel.tunnel`
   - App Group：`group.com.willingforce.bowel`（若全能签改了主应用 ID，App Group 改成 `group.` + 新的主应用 ID，主应用和插件一致）
5. 用带 **网络扩展 / packet-tunnel-provider** 的证书签名并安装。签名后打开 IPA 检查 `Payload/*.app/PlugIns/PacketTunnel.appex` 还在。

Packet Tunnel 需要证书 / 描述文件包含 `packet-tunnel-provider`。个人免费 Apple ID 通常签不出可用的 Network Extension；带该权限的企业证书、付费 Apple Developer 的 Ad Hoc / Development 描述文件，或 TrollStore 才有机会拉起系统 VPN。

打开接管时如果弹出「VPN连线时段失败，因为发生内部错误」，是系统没能启动 PacketTunnel 插件，不是订阅或节点坏了。按上面第 2–5 步重签：插件没签上、没导入权限、Bundle ID 和 App Group 对不上，都会是这句系统报错。安装成功但连接时提示缺少 VPN 权限，同样是签名权限问题，不是 IPA 没编出来。

## 3. 用自己的 Apple 开发者账号签

付费 Apple Developer Program（年费）可以在 [developer.apple.com](https://developer.apple.com) 注册：

| 类型 | Identifier |
| --- | --- |
| App ID | 你的 Bundle ID，例如 `com.你的名字.bowel`，勾选 Network Extensions → Packet Tunnel |
| App ID | 上面那个加上 `.tunnel`，同样勾选 Packet Tunnel |
| App Group | `group.` + 你的 Bundle ID，两个 App ID 都要加入 |

然后任选一种：

- **GitHub 代签**：仓库 Secrets 里放 `IOS_P12_BASE64`、`IOS_P12_PASSWORD`、`IOS_PROFILE_APP`、`IOS_PROFILE_TUNNEL`（两个 `.mobileprovision` 的 base64）。Run workflow 时把 Bundle ID 填成你的 App ID。
- **本地签**：把未签名 IPA 拿到 Mac 上，用 Xcode 或 `codesign` 签；Windows 上用 zsign / 爱思助手等，同样不要拆开 App 和 `.appex` 的 Bundle ID 关系。

## 4. 第一次使用

1. 打开 Bowel，添加提供商（订阅链接、节点链接或扫码）。
2. 打开接管。系统会弹出 VPN 权限；允许后隧道在独立的 Network Extension 进程里跑 mihomo。
3. 按用途选节点，和 Android / 桌面版同一套卡片和皮肤。

## 5. 限制

- 必须在 GitHub 的 macOS runner 上编。Windows / Linux 编不出这只 IPA。
- 官方 `Release` 工作流在推 `v*` 标签时会去找 Willingforce 的签名密钥，这个 fork 没有那些 Secrets，不要用打 `v0.x.x` 标签的方式发 iOS 包；用本工作流，Release 的 tag 是 `ios-v<version>`。
- 隧道源码许可证是 GPL-3.0，见仓库根目录 `TUNNEL-LICENSE.md`。
