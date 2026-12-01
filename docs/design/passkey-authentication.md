# 原生通行密钥认证

三端正常登录直接访问当前实例的 native REST 协议，使用系统通行密钥接口，不加载认证网页、Auth Tab、ArkWeb 或外部浏览器。用户手动发起的 Cloudflare Access 网关授权是独立入口，仍按网关支持的系统 OAuth 流程执行。

## 实例与账号隔离

固定 RP 为 `movie-pilot.org`，用于三端正式签名 App 的域名关联；不要求任意自部署实例域名预先写进安装包。账号、凭据公钥、一次性挑战和登录令牌仍保存在用户所选实例，没有中央账号登录服务。

原生 challenge 使用 `MPN1\0` + `SHA-256(规范化完整实例入口)` + 32 字节随机数。三端在调起系统认证器前校验标记、RP 和当前入口摘要；服务器的 `instance_url` 必须属于管理员通过 App 确认的入口、`APP_DOMAIN` 或 `PASSKEY_NATIVE_INSTANCE_URLS`。完整入口包含反代子路径和非默认端口，不能只比较域名。此约束阻止固定 RP 下恶意实例中继其它实例挑战。

登录只提供当前实例的凭据允许列表，不能省略列表后查询整个 RP 的其它实例账号。注册使用当前实例当前用户的随机 32 字节 user handle，不按用户名、数字 ID 或 localhost 配置确定性派生。服务端继续验证真实 WebAuthn 签名、RP hash、精确 Origin、挑战、用户验证和签名计数；不能由 App 传入来源扩大信任。

取消、超时、关闭页面、切换实例或账号都会终止当前尝试；迟到结果不能提交到新实例或覆盖新会话。密码、OTP、注册和断言完成请求均不自动重放。三端不得输出 challenge、事务 token、断言或带凭据的回调 URL 到日志。

## 平台与发布边界

| 平台 | 原生接口与支持范围 | 正式启用条件 |
| --- | --- | --- |
| iOS / iPadOS | AuthenticationServices；项目最低 iOS 16。已有密钥的重复注册排除 API 从 iOS 17.4 可用；较早系统在已有原生密钥时拒绝再次添加，避免覆盖 | 最终 App ID Prefix + Bundle ID、有效 Associated Domains 签名 entitlement、官方域名 AASA 的 `webcredentials.apps` 三者一致 |
| Android | AndroidX Credential Manager 1.5；项目最低 Android 10；还需要支持 passkey 的系统凭据提供程序与设备锁屏 | 固定域名 `assetlinks.json` 包名与最终 APK 签名证书 SHA-256 一致；实例允许同一证书的 `android:apk-key-hash:...` Origin |
| HarmonyOS | OnlineAuthenticationKit FIDO2 从 HarmonyOS 6.0.0 / API 20 提供；运行时能力检查，不提升整个 App 的最低 API 12 | 精确 RP 的 App Linking、正式 appIdentifier、支持 FIDO2 的实际系统与设备，以及经正式包核验的 clientDataJSON Origin |

iOS 公开 unsigned IPA 默认启用原生通行密钥，并保留 `webcredentials:movie-pilot.org` 的 Associated Domains 声明；正式重签后需核验有效描述文件与 AASA 中的最终 App ID。免费 Personal Team 不支持 Associated Domains，不能完成原生通行密钥认证。只有单独测试其它功能时，才显式设置 `MOVIEPILOT_IOS_NATIVE_PASSKEYS=0` 构建关闭入口及域名权限的临时兼容包；默认发布与默认校验均要求通行密钥启用。开关不绕过平台签名、域名关联或 WebAuthn 校验。

未签名 IPA/HAP 和任意个人重签不能假设继承官方域名关联。Android 调试证书不能当作生产身份。后端默认启用三端的正式来源契约；默认值不表示最终签名、系统域名关联或真机认证已经完成。管理员可显式清空对应平台 Origin 停用；不得为通过测试而放宽来源检查。

`available` 仅表示实例配置，`enabled` 还要求实例已有原生凭据；它们不证明系统能力、正式签名或域名部署成功。未配置或老后端没有原生接口时隐藏原生登录按钮，保留密码登录。系统不支持、关联失败或用户取消时均不自动打开浏览器。

## 域名关联准备

统一 Server 节点已托管固定 RP 域名，可同时公开提供三份关联文件，不需要为每个用户的自部署实例再开一个认证节点。Server 仓库 `docs/NATIVE_PASSKEYS.md` 说明专用 Nginx 路由与文件安装位置；文件独立于官网构建目录，缺失时返回 404，不回退 HTML。关联文件只有公开 App 身份，不接收登录请求或签发用户令牌。

用户自部署业务后端可继续使用正式 App 的固定 RP；若连信任域名也自行替换，须自行构建、正式签名并配置 App 与该域名的双向关联，不能让同一官方 iOS 安装包在运行时信任任意域名。个人重签的 App 也不会自动继承官方身份。

`tools/native-passkey-associations.py` 只接受显式填写的公开发布身份，不读取签名私钥、不自动部署、不给未知平台生成占位信任。输出中不同内容的既有关联文件会阻止覆盖，须人工合并保留已有 App 关系。

```zsh
# 先从最终发布签名与控制台核对环境变量；不使用调试指纹。
python3 tools/native-passkey-associations.py \
  --output /Volumes/DISK/TmpBuild/native-passkey-associations/release \
  --apple-app-id "${APPLE_APP_ID:?填写 App ID Prefix.Bundle ID}" \
  --android-package com.moviepilot.app \
  --android-sha256 "${ANDROID_RELEASE_SHA256:?填写最终签名证书 SHA-256}" \
  --harmony-app-identifier "${HARMONY_APP_IDENTIFIER:?填写正式 appIdentifier}"
```

各平台参数可分别使用；证书轮换时可多次传入 `--android-sha256`。生成的 `native-passkey-backend.env` 仅用于核对 Android Origin，不应作为静态网站文件部署。HarmonyOS 的 appIdentifier 不能推导 WebAuthn Origin，工具不会替它生成启用配置。

待审核的三个文件部署到 `https://movie-pilot.org/.well-known/`：

- `apple-app-site-association`：无扩展名，包含正式 App 的 `webcredentials` 关系。
- `assetlinks.json`：只授予 `common.get_login_creds`，不扩大为处理整个官网所有链接。
- `applinking.json`：正式 appIdentifier 的精确 App Linking 关系，同时完成华为控制台的域名配置。

应以公开有效 TLS、HTTP 200、正确 JSON MIME 类型直接提供文件，不经过登录、Cloudflare Access、验证码或重定向。App 已声明 iOS `webcredentials`、Android `asset_statements`、HarmonyOS `domainVerify`；客户端声明不会代替服务端关联部署。现有网站关联须合并，不可用生成文件覆盖其它产品身份。

生产配置和真机验收前，记录最终 IPA/APK/HAP 的签名身份与 SHA，而不是仅记录本地项目中的标识。Android Origin 为证书 SHA-256 原始 32 字节的无填充 Base64URL，加前缀 `android:apk-key-hash:`，不是十六进制指纹文本的摘要。HarmonyOS 可用 `hdc shell hidumper -s AppDomainVerifyManager` 核验精确 RP 关联；系统回调的 Origin 只记录格式与预期匹配结论，不输出原始断言。

## 老用户迁移

先用原有密码/OTP 登录，再在“设置 → 通行密钥”添加 App 密钥。新实例未声明入口时，管理员点击“启用当前地址”，核对完整地址并确认即可，不必手工编辑环境变量。普通用户需等待管理员先启用。三端登录探测均携带当前入口，首次注册后才显示通行密钥登录按钮。管理页区分 `App` 与 `网页`，删除继续要求当前用户登录密码；删除服务器记录不自动删除系统密码管理器中的私钥。

旧网页密钥绑定原实例 RP，不能通过改数据库 RP 标记直接迁移。后端保留旧网页注册/认证协议，原生与网页凭据互不混用；新版 App 不把旧网页流程当作原生登录的自动降级。数据库升级保留原记录，降级前须删除原生凭据，避免误分类。

登录页主登录按钮独占首行，下方按可用数量排列带图标的“通行密钥”和“Cloudflare”短按钮；一项占满，多项等宽。次级按钮视觉高度为 44 点/逻辑像素，图标与短标签比主按钮小一号；Android 保留 48dp 触控区。网关状态说明只在已授权、检测到挑战或授权进行中显示。

## 验收要求

重签后运行 `python3 tools/ios/verify-native-passkey-signing.py /path/to/MoviePilot.app`，核验实际签名证书、描述文件有效期、官方 `ZJTN8M3KZB.com.moviepilot.app` 身份及 Associated Domains 权限；公开 unsigned IPA 的结构校验不能代替此项。HarmonyOS 发行校验直接检查 HAP 的 ArkTS 字节码中存在标准 `clientDataJSON` 字段，商店编译另核验 `com.moviepilot.client` 与固定 RP 的域名验证声明，避免源码已修复而发布旧包。

本地协议测试使用合成数据验证实例摘要、反代路径、RP、允许列表、取消和会话切换；后端另用真实 P-256 签名与 CBOR 注册响应验证密码学边界。编译、模拟器布局和 mock 测试分别记录，均不替代正式签名包在真机上的系统认证。

每端真机至少覆盖首次注册、重复注册、已有/同步密钥登录、无浏览器窗口、取消/超时、切换实例和账号、同名账号、同本地 ID 的不同实例、子路径和备用入口、来源撤销、旧网页密钥并存与独立删除。不支持的系统保持密码入口；系统调用失败时提示检查系统版本、密码管理器和域名关联，不自动打开浏览器。

参考：[Apple 支持能力与会员要求](https://developer.apple.com/help/account/reference/supported-capabilities-ios)、[Apple passkeys](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys/)、[Android Credential Manager 前置条件](https://developer.android.com/identity/credential-manager/prerequisites)、[Huawei FIDO2 API](https://developer.huawei.com/consumer/en/doc/harmonyos-references/onlineauthentication-passkey-api/)、[Huawei App Linking](https://developer.huawei.com/consumer/en/doc/doccenter-capabilities/app-linking-startupapp)。
