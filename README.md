# 趣智热水（iOS 原生 · 无广告）

趣智校园热水表控制：登录 / 余额 / 开关阀 / 本月账单。纯 SwiftUI，无广告无排行榜。

- 接口：`https://v3-api.china-qzxy.cn`（与官方 App 相同）
- 密码只在前端按官方算法做 MD5 末10位，换取 `loginCode`，不保存明文
- 已签会话存 UserDefaults：`session` / `snCode` / `orderNo`
- 计费由服务端结算，第三方客户端仍正常扣费

## 构建

GitHub Actions `build-ipa`：macos-14 + XcodeGen + xcodebuild（CODE_SIGNING_ALLOWED=NO）→ 未签名 IPA → Release `v1.0.0`。

本地（macOS）：`brew install xcodegen && xcodegen generate && open QzxyHotWater.xcodeproj`
