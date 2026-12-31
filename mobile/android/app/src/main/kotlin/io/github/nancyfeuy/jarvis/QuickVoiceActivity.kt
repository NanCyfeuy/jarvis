package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Where every voice button leads. While the app is in front it listens itself, and otherwise the
 * panel does so over whatever is there. A launcher shortcut clears the task it starts in, so it
 * must not point at [AppActivity], whose screen would be lost.
 */
class QuickVoiceActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (AppActivity.isInSight) {
            QuickVoice.isRequested = true
            startActivity(QuickVoice.appIntent(this))
        } else {
            startActivity(
                Intent(this, VoicePanelActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
            )
        }
        finish()
    }
}
