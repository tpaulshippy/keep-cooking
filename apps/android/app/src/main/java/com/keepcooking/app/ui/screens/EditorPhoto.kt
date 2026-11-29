package com.keepcooking.app.ui.screens

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import java.io.ByteArrayOutputStream
import java.util.Base64

/** Longest edge (px) for the editor full-size photo rendition. */
const val EDITOR_PHOTO_MAX_EDGE = 1024

/** Square edge (px) for the editor thumbnail rendition. */
const val EDITOR_PHOTO_THUMB_EDGE = 256

/** Largest accepted source file — guards decode/OOM on huge picks. */
const val EDITOR_PHOTO_MAX_INPUT_BYTES = 12 * 1024 * 1024

/**
 * Decode bound: sampled decode keeps the in-memory bitmap at or under this
 * longest edge (the full rendition is 1024, so 2048 gives headroom while
 * bounding pixels on huge-but-highly-compressed sources that sail under the
 * 12MB byte cap).
 */
const val EDITOR_PHOTO_DECODE_MAX_EDGE = 2048

/** Pixel cap for the sampled decode (panoramas that fit the edge bound). */
const val EDITOR_PHOTO_DECODE_MAX_PIXELS = 12_000_000

/** JPEG quality for the full-size rendition. */
const val EDITOR_PHOTO_JPEG_QUALITY = 80

/** JPEG quality for the thumbnail rendition. */
const val EDITOR_PHOTO_THUMB_QUALITY = 70

/** Downscaled editor renditions, as `data:image/jpeg;base64,…` URLs. */
data class EditorPhotoData(val original: String, val thumb: String)

/**
 * True for `data:` URLs — what the editor stores in
 * [RecipeEditDraft.photoOriginal]/[RecipeEditDraft.photoThumb]. Such values
 * bypass [resolveRecipePhoto]/signing: Coil loads them directly (decoded to
 * bytes for the model).
 */
fun isPhotoDataUrl(value: String?): Boolean {
    val v = value?.trim().orEmpty()
    return v.length > 5 && v.substring(0, 5).equals("data:", ignoreCase = true)
}

/** `data:image/jpeg;base64,…` URL for JPEG bytes. Pure/JVM-testable. */
fun jpegDataUrl(jpeg: ByteArray): String =
    "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpeg)

/**
 * Base64 payload of a data URL, or null when malformed. Pure/JVM-testable
 * (java.util.Base64 is API 26+, matching minSdk).
 */
fun dataUrlToBytes(dataUrl: String?): ByteArray? {
    val v = dataUrl?.trim() ?: return null
    if (!isPhotoDataUrl(v)) return null
    val comma = v.indexOf(',')
    if (comma < 0 || comma == v.length - 1) return null
    return runCatching { Base64.getDecoder().decode(v.substring(comma + 1)) }.getOrNull()
}

/**
 * Downscaled dimensions preserving aspect ratio with the longest edge capped
 * at [maxEdge]. Pure/JVM-testable.
 */
fun computeDownscaleDims(srcW: Int, srcH: Int, maxEdge: Int = EDITOR_PHOTO_MAX_EDGE): Pair<Int, Int> {
    if (srcW <= 0 || srcH <= 0) return 1 to 1
    val longest = maxOf(srcW, srcH)
    if (longest <= maxEdge) return srcW to srcH
    val scale = maxEdge.toDouble() / longest
    return maxOf(1, (srcW * scale).toInt()) to maxOf(1, (srcH * scale).toInt())
}

/**
 * Power-of-two `inSampleSize` so a [srcW]×[srcH] image decodes within a
 * [reqW]×[reqH] box and [maxPixels]. Pure/JVM-testable.
 */
internal fun calculateInSampleSize(
    srcW: Int,
    srcH: Int,
    reqW: Int = EDITOR_PHOTO_DECODE_MAX_EDGE,
    reqH: Int = EDITOR_PHOTO_DECODE_MAX_EDGE,
    maxPixels: Int = EDITOR_PHOTO_DECODE_MAX_PIXELS,
): Int {
    var sample = 1
    var w = srcW
    var h = srcH
    while ((w > reqW || h > reqH || w * h > maxPixels) && sample < 32) {
        w /= 2
        h /= 2
        sample *= 2
    }
    return sample.coerceAtLeast(1)
}

/**
 * Reads [uri] and produces the two editor renditions: a longest-edge-1024
 * JPEG (q80) plus a 256px center-square-crop JPEG (q70), returned as data
 * URLs. Bounds are decoded first and the pixels sampled down
 * (`inSampleSize`) within [EDITOR_PHOTO_DECODE_MAX_EDGE] /
 * [EDITOR_PHOTO_DECODE_MAX_PIXELS], so huge-but-highly-compressed sources
 * that fit the 12MB byte cap can't OOM the full decode. EXIF orientation is
 * applied to the pixels (framework ExifInterface) and the re-encode strips
 * all other EXIF. Returns null when the source exceeds 12MB (check
 * [isPhotoSourceTooLarge] first for the distinct too-large error) or cannot
 * be decoded. Runs on the caller's thread — call from Dispatchers.IO.
 */
fun processRecipePhoto(context: Context, uri: Uri): EditorPhotoData? {
    if (isPhotoSourceTooLarge(context, uri)) return null
    val bytes = readBytesCapped(context, uri, EDITOR_PHOTO_MAX_INPUT_BYTES + 1L) ?: return null
    if (bytes.size > EDITOR_PHOTO_MAX_INPUT_BYTES) return null
    // Bounds first: never fully decode a huge image at full resolution.
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    val sample = calculateInSampleSize(bounds.outWidth, bounds.outHeight)
    val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
    val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts) ?: return null
    val upright = applyExifOrientation(bytes, decoded)
    try {
        // applyExifOrientation returns the input when no transform applies;
        // otherwise the full-size decoded frame is no longer needed.
        if (upright !== decoded && !decoded.isRecycled) decoded.recycle()
        return renderEditorPhoto(upright)
    } finally {
        if (!upright.isRecycled) upright.recycle()
    }
}

/**
 * Same renditions as [processRecipePhoto] from an already-decoded in-memory
 * frame (already upright and well under the size cap). Null when the frame
 * cannot be encoded.
 */
fun processRecipeBitmap(bitmap: Bitmap): EditorPhotoData? {
    if (bitmap.isRecycled || bitmap.width <= 0 || bitmap.height <= 0) return null
    return renderEditorPhoto(bitmap)
}

/** True when the source is known to exceed [EDITOR_PHOTO_MAX_INPUT_BYTES]. */
fun isPhotoSourceTooLarge(context: Context, uri: Uri): Boolean {
    runCatching {
        context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.SIZE), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val size = cursor.getLong(0)
                    if (size >= 0) return size > EDITOR_PHOTO_MAX_INPUT_BYTES
                }
            }
    }
    runCatching {
        context.contentResolver.openAssetFileDescriptor(uri, "r")?.use {
            if (it.length >= 0) return it.length > EDITOR_PHOTO_MAX_INPUT_BYTES
        }
    }
    return false
}

/** Downscale + crop + JPEG-encode core shared by the URI and bitmap paths. */
private fun renderEditorPhoto(src: Bitmap): EditorPhotoData? {
    val (dw, dh) = computeDownscaleDims(src.width, src.height)
    val full = if (dw == src.width && dh == src.height) {
        src
    } else {
        Bitmap.createScaledBitmap(src, dw, dh, true)
    }
    // Center square crop of the full rendition, then scale to 256.
    val side = minOf(full.width, full.height)
    val cropped = Bitmap.createBitmap(
        full,
        (full.width - side) / 2,
        (full.height - side) / 2,
        side,
        side,
    )
    val thumb = if (side == EDITOR_PHOTO_THUMB_EDGE) {
        cropped
    } else {
        Bitmap.createScaledBitmap(cropped, EDITOR_PHOTO_THUMB_EDGE, EDITOR_PHOTO_THUMB_EDGE, true)
    }
    val fullJpeg = full.compressToJpeg(EDITOR_PHOTO_JPEG_QUALITY) ?: return null
    val thumbJpeg = thumb.compressToJpeg(EDITOR_PHOTO_THUMB_QUALITY) ?: return null
    return EditorPhotoData(jpegDataUrl(fullJpeg), jpegDataUrl(thumbJpeg))
}

/** Reads up to [cap] bytes; null on IO failure or when the cap is exceeded. */
private fun readBytesCapped(context: Context, uri: Uri, cap: Long): ByteArray? {
    return runCatching {
        context.contentResolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(32 * 1024)
            var total = 0L
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                total += n
                if (total > cap) return@runCatching null
                out.write(buf, 0, n)
            }
            out.toByteArray()
        }
    }.getOrNull()
}

/**
 * Rotates/flips [bitmap] per the EXIF orientation tag so camera/gallery
 * frames land upright (BitmapFactory ignores EXIF). All 8 EXIF orientations
 * are mapped (mirrored variants included); returns the original when the
 * orientation is normal or the tag is unreadable.
 */
private fun applyExifOrientation(bytes: ByteArray, bitmap: Bitmap): Bitmap {
    val orientation = runCatching {
        android.media.ExifInterface(bytes.inputStream()).getAttributeInt(
            android.media.ExifInterface.TAG_ORIENTATION,
            android.media.ExifInterface.ORIENTATION_NORMAL,
        )
    }.getOrDefault(android.media.ExifInterface.ORIENTATION_NORMAL)
    val matrix = Matrix()
    when (orientation) {
        android.media.ExifInterface.ORIENTATION_NORMAL -> return bitmap
        android.media.ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
        android.media.ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
        android.media.ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
        android.media.ExifInterface.ORIENTATION_TRANSPOSE -> {
            matrix.postRotate(90f)
            matrix.postScale(-1f, 1f)
        }
        android.media.ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
        android.media.ExifInterface.ORIENTATION_TRANSVERSE -> {
            matrix.postRotate(270f)
            matrix.postScale(-1f, 1f)
        }
        android.media.ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
        else -> return bitmap
    }
    return runCatching {
        Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }.getOrDefault(bitmap)
}

private fun Bitmap.compressToJpeg(quality: Int): ByteArray? {
    val out = ByteArrayOutputStream()
    return if (compress(Bitmap.CompressFormat.JPEG, quality, out)) out.toByteArray() else null
}
