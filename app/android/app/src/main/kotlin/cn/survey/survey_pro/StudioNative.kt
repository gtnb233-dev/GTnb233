package cn.survey.survey_pro

import android.content.ContentValues
import android.content.Context
import android.graphics.BitmapFactory
import android.provider.MediaStore
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object StudioNative {
    @Synchronized
    fun config(input: ByteArray, seal: Boolean): ByteArray {
        val alias = "SurveyGT.Studio.v1"
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val key = store.getKey(alias, null) as? SecretKey ?: run {
            require(seal)
            KeyGenerator.getInstance("AES", "AndroidKeyStore").apply {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            }.generateKey()
        }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        if (seal) {
            c.init(Cipher.ENCRYPT_MODE, key)
            return c.iv + c.doFinal(input)
        }
        c.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, input, 0, 12))
        return c.doFinal(input, 12, input.size - 12)
    }

    @Synchronized
    fun history(ctx: Context, scope: String, payload: ByteArray?, id: Long?): Any {
        ctx.openOrCreateDatabase("studio.db", Context.MODE_PRIVATE, null).use { db ->
            db.execSQL("CREATE TABLE IF NOT EXISTS snapshots(id INTEGER PRIMARY KEY, scope TEXT, stamp INTEGER, data BLOB)")
            db.execSQL("CREATE INDEX IF NOT EXISTS snap_scope ON snapshots(scope,id)")
            if (payload != null) {
                db.beginTransaction()
                try {
                    db.execSQL("INSERT INTO snapshots(scope,stamp,data) VALUES(?,?,?)",arrayOf(scope,System.currentTimeMillis(),payload))
                    db.execSQL("DELETE FROM snapshots WHERE scope=? AND id NOT IN (SELECT id FROM snapshots WHERE scope=? ORDER BY id DESC LIMIT 20)",arrayOf(scope,scope))
                    db.setTransactionSuccessful()
                } finally { db.endTransaction() }
                return true
            }
            if (id != null) {
                db.rawQuery("SELECT data FROM snapshots WHERE scope=? AND id=?",arrayOf(scope,id.toString())).use { c ->
                    check(c.moveToFirst())
                    return c.getBlob(0)
                }
            }
            db.rawQuery("SELECT id,stamp FROM snapshots WHERE scope=? ORDER BY id DESC",arrayOf(scope)).use { c ->
                val list = mutableListOf<List<Long>>()
                while(c.moveToNext()) list.add(listOf(c.getLong(0), c.getLong(1)))
                return list
            }
        }
    }

    fun save(ctx: Context, bytes: ByteArray, ext: String): String {
        val name = "SurveyGT_" + System.currentTimeMillis() + "." + ext
        val resolver = ctx.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, if(ext=="xlsx") "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" else "application/octet-stream")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = requireNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
        try {
            requireNotNull(resolver.openOutputStream(uri)).use { it.write(bytes) }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null)==1)
            return "Download/$name"
        } catch(e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }

    fun read(bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            try {
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                while (maxOf(opts.outHeight,opts.outWidth)/opts.inSampleSize.coerceAtLeast(1)>4096) {
                    opts.inSampleSize = opts.inSampleSize.coerceAtLeast(1)*2
                }
                opts.inJustDecodeBounds = false
                val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts))
                val engine = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                engine.process(InputImage.fromBitmap(bitmap,0))
                    .addOnSuccessListener { doc ->
                        val lines = doc.textBlocks.flatMap { it.lines }.filter { it.boundingBox != null }
                            .sortedBy { it.boundingBox!!.centerY() }
                        val rows = mutableListOf<MutableList<com.google.mlkit.vision.text.Text.Line>>()
                        for (line in lines) {
                            val box = line.boundingBox!!
                            val anchor = rows.lastOrNull()?.first()?.boundingBox
                            if (anchor==null || box.centerY()-anchor.centerY()>minOf(box.height(),anchor.height())*0.5) {
                                rows.add(mutableListOf())
                            }
                            rows.last().add(line)
                        }
                        result.success(rows.joinToString("\n") { row ->
                            row.sortedBy { it.boundingBox!!.left }.joinToString("\t") { it.text }
                        })
                    }
                    .addOnFailureListener { result.error("OCR","No readable image",null) }
                    .addOnCompleteListener { engine.close(); bitmap.recycle() }
            } catch (_:Exception) { result.error("OCR","Image could not be decoded",null) }
        }.start()
    }
}
