package com.raindrop.client.core

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import uniffi.raindrop_app.PlatformException

/** Keeps secrets in a [file], encrypted under a key that the phone's keystore never hands out. */
class Secrets(context: Context, file: String = "secrets") {
    private val file = context.getSharedPreferences(file, Context.MODE_PRIVATE)

    fun names(): Set<String> = file.all.keys

    fun read(name: String): String? = failing {
        val kept = file.getString(name, null) ?: return null
        val bytes = Base64.decode(kept, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, bytes, 0, NONCE_BYTES))
        cipher.updateAAD(name.toByteArray())
        cipher.doFinal(bytes, NONCE_BYTES, bytes.size - NONCE_BYTES).decodeToString()
    }

    fun write(name: String, value: String) = failing {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        // So that one secret cannot be put in the place of another.
        cipher.updateAAD(name.toByteArray())
        val bytes = cipher.iv + cipher.doFinal(value.toByteArray())
        file.edit(commit = true) { putString(name, Base64.encodeToString(bytes, Base64.NO_WRAP)) }
    }

    fun delete(name: String) = file.edit(commit = true) { remove(name) }

    @Synchronized
    private fun key(): SecretKey {
        val keystore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (keystore.getKey(KEY, null) as? SecretKey)?.let { return it }
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        val made = KeyGenParameterSpec.Builder(KEY, purposes)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(made)
            generateKey()
        }
    }

    private inline fun <T> failing(work: () -> T): T = try {
        work()
    } catch (error: GeneralSecurityException) {
        throw PlatformException.Failed("The keystore failed: ${error.message ?: error.javaClass.simpleName}")
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val KEY = "raindrop.secrets"
        const val CIPHER = "AES/GCM/NoPadding"
        const val NONCE_BYTES = 12
        const val TAG_BITS = 128
    }
}
