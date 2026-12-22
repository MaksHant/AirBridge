package com.shazan.airbridge.clipboard

import android.app.Activity
import android.os.Bundle
import com.shazan.airbridge.R
import com.shazan.airbridge.ui.common.toast

/**
 * The "Paste" of a clipboard text that came from another device: the text waited in the notification
 * instead of landing on this phone's clipboard by itself, and this puts it there when the user taps it.
 * No window of its own - the notification is the whole interface.
 */
class ClipInActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val ok = ClipboardSync.applyIncoming()
        if (ok) toast(this, getString(R.string.clip_in_done))
        finish()
    }
}
