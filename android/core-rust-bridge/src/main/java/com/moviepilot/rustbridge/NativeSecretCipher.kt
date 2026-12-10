package com.moviepilot.rustbridge

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** 隔离系统密钥操作，存储合同可在 JVM 使用独立测试密钥验证而不替换生产读写逻辑。 */
internal interface NativeSecretCipher {
    /** 加密包含实例绑定的完整载荷，调用方不得单独存放明文秘密。 */
    fun encrypt(plain: String): String

    /** 解密失败或密文损坏时返回未知，禁止将错误数据作为有效凭据。 */
    fun decrypt(encoded: String): String?
}

/** 复用既有 Android Keystore 密钥与 AES-GCM 格式，供原生秘密存储使用。 */
internal class AndroidKeystoreSecretCipher : NativeSecretCipher {
    /** 加载或创建只存在于 Android Keystore 的 256 位加密密钥。 */
    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    /** 为每份载荷生成独立 IV，将 IV 与认证密文一起编码。 */
    override fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        return Base64.encodeToString(cipher.iv + cipher.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    /** 验证 GCM 认证标签；错误、旧格式异常和损坏载荷均不得返回部分明文。 */
    override fun decrypt(encoded: String): String? = runCatching {
        val combined = Base64.decode(encoded, Base64.NO_WRAP)
        require(combined.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, combined.copyOfRange(0, 12)))
        String(cipher.doFinal(combined.copyOfRange(12, combined.size)), Charsets.UTF_8)
    }.getOrNull()

    companion object {
        private const val KEY_ALIAS = "moviepilot_secret_aes_key_v1"
    }
}
