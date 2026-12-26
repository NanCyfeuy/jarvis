package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Opens the app to listen. A launcher shortcut clears the task it starts in, so it must not point
 * at [MainActivity], whose screen would be lost.
 */
class QuickVoiceActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        QuickVoice.isRequested = true
        startActivity(
            Intent(this, MainActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ),
        )
        finish()
    }
}
