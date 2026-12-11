package com.example.saarthi_core.guardian

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Carries a pill tapped in the notification's own layout to [GuardianService]. A custom view has no "needs unlock"
 * switch the way a system action does; an activity does: on a locked phone Android asks for the unlock before it
 * starts. So stopping protection or cancelling an SOS still needs the owner. No UI; finishes at once.
 */
class NotiActionActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val action = intent?.getStringExtra(EXTRA_ACTION)
        if (action in ALLOWED) {
            try {
                startService(Intent(this, GuardianService::class.java).setAction(action))
            } catch (e: Exception) {
                // the service is gone (protection already off): nothing to do
            }
        }
        finish()
    }

    companion object {
        const val EXTRA_ACTION = "saarthi_core_action"
        private val ALLOWED = setOf(GuardianService.ACTION_STOP, GuardianService.ACTION_IM_SAFE)
    }
}
