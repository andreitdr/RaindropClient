package com.raindrop.client.core

import android.content.Context
import com.google.android.gms.auth.blockstore.Blockstore
import com.google.android.gms.auth.blockstore.DeleteBytesRequest
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest
import com.google.android.gms.auth.blockstore.StoreBytesData
import com.google.android.gms.tasks.Task
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import uniffi.raindrop_app.PlatformException

/**
 * One entry in Google's Block Store, which a new phone that is set up from the person's Google Account brings back.
 * What is in it is the core's business.
 */
class GoogleBackup(context: Context) {
    private val store = Blockstore.getClient(context)

    /**
     * Android 9 or later, with a screen lock. Otherwise Google could read it, and it would be no backup at all: the
     * core asks each time before it writes.
     */
    suspend fun isEncrypted(): Boolean = store.isEndToEndEncryptionAvailable.answer()

    suspend fun read(): ByteArray? {
        val wanted = RetrieveBytesRequest.Builder().setKeys(listOf(KEY)).build()
        return store.retrieveBytes(wanted).answer().blockstoreDataMap[KEY]?.bytes
    }

    suspend fun write(bytes: ByteArray) {
        val kept = StoreBytesData.Builder().setKey(KEY).setBytes(bytes).setShouldBackupToCloud(true)
        store.storeBytes(kept.build()).answer()
    }

    suspend fun delete() {
        store.deleteBytes(DeleteBytesRequest.Builder().setKeys(listOf(KEY)).build()).answer()
    }

    private suspend fun <T> Task<T>.answer(): T = suspendCancellableCoroutine { waiting ->
        addOnSuccessListener { waiting.resume(it) }
        addOnFailureListener { waiting.resumeWithException(PlatformException.Failed(it.message ?: "no answer")) }
    }

    private companion object {
        const val KEY = "com.raindrop.identity_backup"
    }
}
