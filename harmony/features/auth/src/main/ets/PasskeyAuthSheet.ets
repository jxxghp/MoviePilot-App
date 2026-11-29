import { webview } from '@kit.ArkWeb';
import { PasskeyAuthManager, RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { HarmonySheetHeader } from '@moviepilot/design_system';

/** 只承载当前实例的一次性公开认证页，不注入业务凭据或插件桥接。 */
@Component
export struct HarmonyPasskeyAuthSheet {
  @Prop authorizeUrl: string = '';
  @Prop serverUrl: string = '';
  onClose: () => void = () => {};
  private controller: webview.WebviewController = new webview.WebviewController();

  /** 只放行实例内导航，并在容器内部消费回调，避免系统再次拉起浏览器或 App。 */
  private interceptNavigation(target: string): boolean {
    if (/^moviepilot:\/\/passkey\/callback(?:[?#]|$)/.test(target)) {
      PasskeyAuthManager.shared().handleCallbackUrl(target);
      return true;
    }
    return !RustCoreBridge.serverAddressContains(this.serverUrl, target);
  }

  /** 主文档加载失败时释放当前事务，允许从登录页重新发起认证。 */
  private failAuthentication(): void {
    PasskeyAuthManager.shared().failPending();
    this.onClose();
  }

  /** 使用系统半模态的独立隐私浏览上下文显示认证页与关闭入口。 */
  build() {
    Column() {
      HarmonySheetHeader({ title: '通行密钥认证', cancelText: '关闭', onCancel: this.onClose })
      Text(this.serverUrl).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 20, right: 20, bottom: 10 }).width('100%')
      Web({ src: this.authorizeUrl, controller: this.controller, incognitoMode: true })
        .javaScriptAccess(true)
        .domStorageAccess(false)
        .fileAccess(false)
        .mixedMode(MixedMode.None)
        .onLoadIntercept((event) => this.interceptNavigation(event.data.getRequestUrl()))
        .onErrorReceive((event) => {
          if (event.request.isMainFrame()) { this.failAuthentication(); }
        })
        .onSslErrorEventReceive((event) => {
          event.handler.handleCancel();
          this.failAuthentication();
        })
        .width('100%').layoutWeight(1)
    }
    .width('100%').height('100%')
  }
}
