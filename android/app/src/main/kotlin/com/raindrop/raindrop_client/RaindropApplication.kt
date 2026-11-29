package com.raindrop.raindrop_client

import android.app.Application
import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions

/**
 * Sets up Firebase, for pushes, from what the build was given — not from a
 * `google-services.json`, so a build made without the publisher's Firebase project (a fresh
 * clone, a fork, CI without its secrets) still builds and runs, and simply receives no pushes.
 * The four values are the `raindrop.fcm.*` Gradle properties, generated as string resources
 * (`android/app/build.gradle.kts`); see docs/notifications.md.
 */
class RaindropApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val project = FcmProject.of(this) ?: return
        if (FirebaseApp.getApps(this).isNotEmpty()) return
        FirebaseApp.initializeApp(
            this,
            FirebaseOptions.Builder()
                .setProjectId(project.projectId)
                .setApplicationId(project.appId)
                .setApiKey(project.apiKey)
                .setGcmSenderId(project.senderId)
                .build(),
        )
    }

    companion object {
        /** Whether this build was given a Firebase project to receive pushes through. */
        fun pushConfigured(context: Context): Boolean = FcmProject.of(context) != null
    }
}

/** The Firebase project this build receives pushes through, or null when it was given none. */
private data class FcmProject(
    val projectId: String,
    val appId: String,
    val apiKey: String,
    val senderId: String,
) {
    companion object {
        fun of(context: Context): FcmProject? {
            val project = FcmProject(
                projectId = context.getString(R.string.raindrop_fcm_project_id),
                appId = context.getString(R.string.raindrop_fcm_app_id),
                apiKey = context.getString(R.string.raindrop_fcm_api_key),
                senderId = context.getString(R.string.raindrop_fcm_sender_id),
            )
            val complete = listOf(project.projectId, project.appId, project.apiKey, project.senderId)
                .all { it.isNotEmpty() }
            return if (complete) project else null
        }
    }
}
