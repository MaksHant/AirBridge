package com.shazan.airbridge.clipboard

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * "Send to AirBridge" in the text selection menu: long-press a text, pick this entry, and the selected
 * text goes to the connected devices - the same push a tap on the bubble does, without touching the
 * clipboard. The selection is handed back unchanged, so nothing in the app it came from changes.
 *
 * It is a `PROCESS_TEXT` activity (`android.intent.action.PROCESS_TEXT`), which is the only way an app
 * can put an entry into that menu.
 */
class SendTextActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString().orEmpty()
        if (text.isNotEmpty()) {
            // "manual" = the user asked for it: sent even if it looks like something already sent, with feedback.
            ClipboardSync.pushText(text, "manual")
        }
        setResult(RESULT_OK, Intent().putExtra(Intent.EXTRA_PROCESS_TEXT, text))
        finish()
    }
}
