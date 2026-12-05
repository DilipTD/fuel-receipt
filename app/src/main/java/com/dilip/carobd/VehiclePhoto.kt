package com.dilip.carobd

import android.app.AlertDialog
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.MediaStore

/** Lets the user add their own photo of a vehicle: take one with the camera or choose one from the phone. */
object VehiclePhoto {
    const val REQ_CAM = 97
    const val REQ_PICK = 98

    private var camUri: Uri? = null
    private var pending: ((Bitmap?) -> Unit)? = null

    /** Asks "Take photo or choose from gallery" and calls [onPhoto] with the picture (null if it could not be read). */
    fun choose(a: MainActivity, onPhoto: (Bitmap?) -> Unit) {
        pending = onPhoto
        AlertDialog.Builder(a, android.R.style.Theme_Material_Dialog_Alert).setTitle("Vehicle photo")
            .setItems(arrayOf("Take a photo", "Choose from gallery")) { _, i -> if (i == 0) camera(a) else gallery(a) }
            .setNegativeButton("Cancel") { _, _ -> pending = null }.show()
    }

    /** Opens the camera directly and calls [onPhoto] with the picture. */
    fun take(a: MainActivity, onPhoto: (Bitmap?) -> Unit) { pending = onPhoto; camera(a) }

    private fun camera(a: MainActivity) {
        try {
            val cv = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "carobd_vehicle_${System.currentTimeMillis()}.jpg")
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                if (android.os.Build.VERSION.SDK_INT >= 29) put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/CarOBD")
            }
            camUri = a.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv)
            @Suppress("DEPRECATION") a.startActivityForResult(Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, camUri), REQ_CAM)
        } catch (_: Exception) { a.ui.toast("Camera not available – use Choose from gallery") }
    }

    private fun gallery(a: MainActivity) {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply { addCategory(Intent.CATEGORY_OPENABLE); type = "image/*" }
        try { @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_PICK) } catch (_: Exception) { a.ui.toast("No gallery app found") }
    }

    /** Called from MainActivity.onActivityResult for [REQ_CAM] and [REQ_PICK]. */
    fun result(a: MainActivity, req: Int, ok: Boolean, uri: Uri?) {
        val cb = pending; pending = null
        val src = if (req == REQ_CAM) camUri else uri
        if (!ok || src == null || cb == null) {
            if (req == REQ_CAM) camUri?.let { try { a.contentResolver.delete(it, null, null) } catch (_: Exception) {} }
            return
        }
        val bmp = decode(a, src)
        if (req == REQ_CAM) try { a.contentResolver.delete(src, null, null) } catch (_: Exception) {}
        camUri = null
        if (bmp == null) a.ui.toast("Could not read the photo")
        cb(bmp)
    }

    /** Reads an image, scaled so its longer side is at most [maxSide] pixels and turned upright using its EXIF orientation. */
    fun decode(a: MainActivity, uri: Uri, maxSide: Int = 1280): Bitmap? = try {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        a.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
        val raw = a.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }
        val deg = try {
            a.contentResolver.openInputStream(uri)?.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f; ExifInterface.ORIENTATION_ROTATE_180 -> 180f; ExifInterface.ORIENTATION_ROTATE_270 -> 270f; else -> 0f
                }
            } ?: 0f
        } catch (_: Exception) { 0f }
        if (raw == null) null else if (deg == 0f) raw else Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, Matrix().apply { postRotate(deg) }, true)
    } catch (_: Exception) { null }
}
