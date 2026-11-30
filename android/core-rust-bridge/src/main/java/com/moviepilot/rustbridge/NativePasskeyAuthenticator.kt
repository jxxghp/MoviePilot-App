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
        } catch (error: CreateCredentialCancellationException) {
            throw PasskeyCanceledException()
        }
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
