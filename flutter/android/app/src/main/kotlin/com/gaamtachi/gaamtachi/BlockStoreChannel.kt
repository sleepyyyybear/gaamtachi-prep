package com.gaamtachi.gaamtachi

import android.content.Context
import com.google.android.gms.auth.blockstore.Blockstore
import com.google.android.gms.auth.blockstore.DeleteBytesRequest
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest
import com.google.android.gms.auth.blockstore.StoreBytesData
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Channel `gaamtachi/blockstore`: keeps the 32-byte backup key in Google's Block Store so a new
 * Android phone can find it again. Written from Google's Block Store documentation and not run.
 *
 * Block Store restores to a new phone only when the person restores from a cloud backup of the
 * old phone; the end-to-end encrypted copy needs Android 9+ and a screen lock, and cloud
 * restore on non-Pixel phones needs Android 12+. The app also shows the key for copying, because
 * none of this is guaranteed.
 *
 *   save({key: bytes})                 -> null
 *   read()                             -> bytes or null
 *   delete()                           -> null
 *   isEndToEndEncryptionAvailable()    -> bool
 */
object BlockStoreChannel {
    private const val KEY = "gaamtachi_backup_key_v2"

    fun register(context: Context, messenger: BinaryMessenger) {
        val client = Blockstore.getClient(context)
        MethodChannel(messenger, "gaamtachi/blockstore").setMethodCallHandler { call, result ->
            when (call.method) {
                "save" -> {
                    val bytes = call.argument<ByteArray>("key")
                    if (bytes == null || bytes.size != 32) {
                        result.error("bad_args", "key must be 32 bytes", null)
                        return@setMethodCallHandler
                    }
                    val data = StoreBytesData.Builder()
                        .setBytes(bytes)
                        .setKey(KEY)
                        .setShouldBackupToCloud(true)
                        .build()
                    client.storeBytes(data)
                        .addOnSuccessListener { result.success(null) }
                        .addOnFailureListener { result.error("blockstore", it.message, null) }
                }
                "read" -> {
                    val request = RetrieveBytesRequest.Builder().setKeys(listOf(KEY)).build()
                    client.retrieveBytes(request)
                        .addOnSuccessListener { r -> result.success(r.blockstoreDataMap[KEY]?.bytes) }
                        .addOnFailureListener { result.error("blockstore", it.message, null) }
                }
                "delete" -> {
                    val request = DeleteBytesRequest.Builder().setKeys(listOf(KEY)).build()
                    client.deleteBytes(request)
                        .addOnSuccessListener { result.success(null) }
                        .addOnFailureListener { result.error("blockstore", it.message, null) }
                }
                "isEndToEndEncryptionAvailable" -> {
                    client.isEndToEndEncryptionAvailable
                        .addOnSuccessListener { result.success(it) }
                        .addOnFailureListener { result.success(false) }
                }
                else -> result.notImplemented()
            }
        }
    }
}
