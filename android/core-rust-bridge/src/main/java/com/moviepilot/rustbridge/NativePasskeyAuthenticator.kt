package com.moviepilot.rustbridge

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialProviderConfigurationException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException

/** 仅携带固定操作指引，不泄露系统异常中的凭据或请求内容。 */
class NativePasskeyException(message: String) : Exception(message)

/** 通过 Android Credential Manager 调用系统通行密钥提供器，不启动浏览器或自建 WebView。 */
object NativePasskeyAuthenticator {
    /** 使用后端一次性请求选项取得标准 WebAuthn assertion JSON。 */
    suspend fun authenticate(context: Context, requestOptionsJson: String): String {
        val activity = context.findActivity() ?: error("activity_required")
        val manager = CredentialManager.create(activity)
        try {
            val result = manager.getCredential(
                context = activity,
                request = GetCredentialRequest(
                    credentialOptions = listOf(
                        GetPublicKeyCredentialOption(requestJson = requestOptionsJson),
                    ),
                ),
            )
            val credential = result.credential as? PublicKeyCredential
                ?: error("credential_type_unsupported")
            return credential.authenticationResponseJson
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: GetCredentialCancellationException) {
            throw PasskeyCanceledException()
        } catch (error: GetCredentialException) {
            throw NativePasskeyException(systemFailureMessage(error))
        }
    }

    /** 使用当前已登录实例的一次性注册选项创建系统通行密钥。 */
    suspend fun register(context: Context, requestOptionsJson: String): String {
        val activity = context.findActivity() ?: error("activity_required")
        try {
            val result = CredentialManager.create(activity).createCredential(
                context = activity,
                request = CreatePublicKeyCredentialRequest(requestJson = requestOptionsJson),
            ) as? CreatePublicKeyCredentialResponse ?: error("credential_type_unsupported")
            return result.registrationResponseJson
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: CreateCredentialCancellationException) {
            throw PasskeyCanceledException()
        } catch (error: CreateCredentialException) {
            throw NativePasskeyException(systemFailureMessage(error))
        }
    }

    /** 对系统错误分类，只展示用户可操作的固定说明；不能据此放宽 RP 或浏览器回退。 */
    internal fun systemFailureMessage(error: Exception): String = when (error) {
        is NoCredentialException -> "未找到当前实例的通行密钥，请先用密码登录，再到设置中添加。"
        is GetCredentialProviderConfigurationException, is CreateCredentialProviderConfigurationException ->
            "当前设备没有可用的通行密钥提供方，请在系统设置中启用支持通行密钥的密码管理器。"
        is GetCredentialUnsupportedException, is CreateCredentialUnsupportedException ->
            "当前系统不支持原生通行密钥，请升级系统并检查密码管理器支持情况。"
        else -> "系统通行密钥验证失败，请检查 App 签名、域名关联和系统密码管理器后重试。"
    }

    /** 从 Compose 当前上下文中取出承载 Credential Manager UI 的 Activity。 */
    private fun Context.findActivity(): Activity? {
        var current: Context = this
        while (current is ContextWrapper) {
            if (current is Activity) return current
            current = current.baseContext
        }
        return current as? Activity
    }
}
