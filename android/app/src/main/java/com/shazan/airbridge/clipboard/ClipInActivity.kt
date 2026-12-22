package com.shazan.airbridge.clipboard

import android.app.Activity
import android.os.Bundle

/**
 * Nothing to do any more: a text that comes from another device goes straight onto the clipboard again
 * ([ClipboardSync.onRemote]), so there is no notification to confirm. The class stays because the
 * manifest still names it.
 */
class ClipInActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        finish()
    }
}
