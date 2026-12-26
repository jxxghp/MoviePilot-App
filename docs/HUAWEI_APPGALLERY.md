# 鸿蒙商店发布

商店版固定使用 `com.moviepilot.client`，GitHub 原有 HAP 保持 `com.moviepilot.app`，两个应用分别安装，不能跨包名覆盖升级。

鸿蒙版本号由 `VERSION_HARMONY` 单独维护；当前入口 HAP 声明 `phone` 与 `tablet`（覆盖手机、折叠屏与平板），商店包校验会拒绝引入 `2in1` 或 `tv`（智慧屏由独立 `tv_entry` 承载）。

`.app` 是商店发布文件，不能作为用户可直接安装的文件。`app_gallery` 类型的正式 Profile 也不允许普通真机通过 bm 直接安装。因此保留 GitHub 的 unsigned HAP 供自行签名调试，同时额外生成签名的 `harmony-appgallery.app` 用于商店分发；不要把它宣传成通用侧载安装包。

## GitHub 配置

仓库 Secrets：

- `HARMONY_RELEASE_KEYSTORE_BASE64`：发布 PKCS#12 的 Base64。
- `HARMONY_RELEASE_STORE_PASSWORD`：密钥库与私钥口令。
- `HARMONY_RELEASE_KEY_ALIAS`：私钥别名。
- `HARMONY_RELEASE_CERTIFICATE_BASE64`：华为发布证书链的 Base64。
- `HARMONY_RELEASE_PROFILE_BASE64`：对应商店包名的发布 Profile 的 Base64。
- `HUAWEI_APP_ID`：商店应用 ID。
- `HUAWEI_SERVICE_ACCOUNT_JSON`：开发者级 Service Account 原始 JSON，角色为 APP 管理员。

不保存华为登录密码、短信验证码或审核测试账号。证书续期时更新对应 Secrets，保留原私钥和商店应用身份，避免更新身份漂移。

仓库 Variables：

- `HUAWEI_SYNC_ENABLED=true`：三端 Release 工作流成功且已生成正式 GitHub Release 后，自动构建并同步商店草稿。
- `HUAWEI_AUTO_SUBMIT=true`：同步后进一步提交审核；缺省为 false。

首次备案、隐私政策、权限说明、截图、分级及审核资料必须先在华为控制台完善。首次上架完成前保持两个开关关闭。同步操作不会伪造或覆盖这些资质材料，不会自动撤回已在审核的版本。审核由华为完成，API 成功提交不等于审核通过或已经上架。

## 手动运行与验收

在 Actions 的 **Huawei AppGallery Sync** 中选择已发布的 Release 标签：

1. `check`：仅验证服务账号及应用访问权限，不修改草稿。
2. `build`：编译、签名并验签，将商店包保存为工作流 Artifact，不上传商店或改动 GitHub Release。
3. `upload`：附加商店包与独立校验文件到该 GitHub Release，并同步华为草稿。
4. `submit`：完成上传、等待解析，再提交审核。调用前需确认草稿资料已齐备。

若需要直接打包最新源码而不发布三端 GitHub Release，可填写 `source_ref=v2` 或同仓库的完整提交 SHA。工作流先解析并固定源码提交，重新编译该提交的 Rust 内核和 HAP，再构建正式签名 APP；此模式不创建或修改 GitHub Release。为了便于复核，正式提审优先传入完整 SHA。原有 `release_tag` 在此模式下不使用，`build`、`upload`、`submit` 的职责保持不变。

自动流程验证 Release 标签解析后的 SHA 与触发构建 SHA 一致，复用该 Release HAP 中已通过校验和验证的 arm64 Rust 动态库，仅重新编译商店包名对应的 ArkTS/资源，避免重复构建 Rust。商店 APP 外层单独签名并验签；HAP 的最终分发签名由华为处理。

私钥仅解码到 runner.temp 下权限受限的临时目录，并在签名完成或失败后清理。口令通过签名工具交互输入，不写入命令行参数。上传存储服务器时使用单独的 OBS 授权，不向存储地址转发服务账号 JWT。工作流不会打印完整应用信息，避免泄露控制台保存的审核账号与联系方式。

## 官方文档

- [服务端鉴权](https://developer.huawei.com/consumer/cn/doc/App/agc-help-connect-api-obtain-server-auth-0000002271134661/)
- [获取上传地址](https://developer.huawei.com/consumer/cn/doc/App/agc-help-upload-api-upload-url-0000002236201294/)
- [更新软件包信息](https://developer.huawei.com/consumer/cn/doc/App/agc-help-publish-api-app-package-info-update-0000002236201250/)
- [提交审核](https://developer.huawei.com/consumer/cn/doc/App/agc-help-publish-api-app-submit-0000002271160585/)
- [软件包上传与打包签名 FAQ](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/appgallery-kit-faq-0005/)
- [bm 安装限制](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/bm-tool/)
