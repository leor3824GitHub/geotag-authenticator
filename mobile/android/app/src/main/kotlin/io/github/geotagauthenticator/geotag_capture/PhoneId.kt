package io.github.geotagauthenticator.geotag_capture

import android.annotation.SuppressLint
import android.content.Context
import android.provider.Settings
import java.security.MessageDigest

/** Tells phones apart, so that clearing the app's data does not make one phone count as several. */
object PhoneId {
    /**
     * Android gives each app its own ID, so this cannot be matched with other apps. It lasts until a factory reset.
     * Only the hash leaves this function.
     */
    @SuppressLint("HardwareIds")
    fun hash(context: Context): String? {
        val id = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)
        if (id.isNullOrBlank()) return null
        return MessageDigest.getInstance("SHA-256").digest("geotag-phone-v1:$id".toByteArray())
            .joinToString("") { "%02x".format(it) }
    }
}
