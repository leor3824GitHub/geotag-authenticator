package io.github.geotagauthenticator.geotag_capture

import android.content.Context
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.Tasks
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityException
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import com.google.android.play.core.integrity.model.StandardIntegrityErrorCode
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit

/** Google Play's proof that this is a genuine phone and an unchanged app. Call it off the main thread. */
object PlayIntegrity {
    private const val ATTEMPTS = 3
    private const val TIMEOUT_S = 15L

    // Google asks for these to be tried again after a pause.
    private val temporary = setOf(
        StandardIntegrityErrorCode.NETWORK_ERROR,
        StandardIntegrityErrorCode.TOO_MANY_REQUESTS,
        StandardIntegrityErrorCode.GOOGLE_SERVER_UNAVAILABLE,
        StandardIntegrityErrorCode.CLIENT_TRANSIENT_ERROR,
        StandardIntegrityErrorCode.INTERNAL_ERROR,
    )

    private var provider: StandardIntegrityTokenProvider? = null

    /** A token bound to [requestHash], which the server compares with the manifest it received. */
    @Synchronized
    fun token(context: Context, cloudProject: Long, requestHash: String): String {
        var attempt = 1
        while (true) {
            try {
                val ready = provider ?: prepare(context, cloudProject).also { provider = it }
                val request = StandardIntegrityTokenRequest.builder().setRequestHash(requestHash).build()
                return await(ready.request(request)).token()
            } catch (e: StandardIntegrityException) {
                val expired = e.errorCode == StandardIntegrityErrorCode.INTEGRITY_TOKEN_PROVIDER_INVALID
                if (expired) provider = null
                if (attempt == ATTEMPTS || !(expired || e.errorCode in temporary)) throw e
                if (!expired) Thread.sleep(1000L shl (attempt - 1))
                attempt++
            }
        }
    }

    private fun prepare(context: Context, cloudProject: Long): StandardIntegrityTokenProvider {
        val request = PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(cloudProject).build()
        return await(IntegrityManagerFactory.createStandard(context).prepareIntegrityToken(request))
    }

    private fun <T> await(task: Task<T>): T = try {
        Tasks.await(task, TIMEOUT_S, TimeUnit.SECONDS)
    } catch (e: ExecutionException) {
        throw e.cause ?: e
    }
}
