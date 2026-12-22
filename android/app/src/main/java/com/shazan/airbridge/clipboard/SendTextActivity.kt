package com.shazan.airbridge.clipboard

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import com.shazan.airbridge.R
import com.shazan.airbridge.connection.ConnectionHub
import com.shazan.airbridge.connection.session.Session
import com.shazan.airbridge.ui.common.toast

/**
 * "Send to AirBridge" in the text selection menu: long-press a text, pick this entry, and the selected
 * text goes to the connected devices - the same push a tap on the bubble does, without touching the
 * clipboard. The selection is handed back unchanged, so nothing in the app it came from changes.
 *
 * One device connected: it goes there at once. Several: a list to pick from. None: a notice.
 * It is a `PROCESS_TEXT` activity (`android.intent.action.PROCESS_TEXT`), which is the only way an app
 * can put an entry into that menu.
 */
class SendTextActivity : Activity() {
    private var text: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        text = intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString().orEmpty()
        setResult(RESULT_OK, Intent().putExtra(Intent.EXTRA_PROCESS_TEXT, text))
        if (text.isEmpty()) { finish(); return }
        val targets = ConnectionHub.readySessions().filter { "clip" in it.peerCaps }
        when (targets.size) {
            0 -> { toast(this, getString(R.string.sh_no_devices)); finish() }
            1 -> sendTo(targets.first())
            else -> AlertDialog.Builder(this)
                .setTitle(R.string.send_to_airbridge)
                .setItems(targets.map { it.peerName }.toTypedArray()) { _, i -> sendTo(targets[i]) }
                .setOnCancelListener { finish() }
                .show()
        }
    }

    private fun sendTo(s: Session) {
        val id = s.peerId
        val ok = id != null && ClipboardSync.sendTextTo(id, text)
        toast(this, if (ok) getString(R.string.cs_copied_to, s.peerName) else getString(R.string.sh_no_devices))
        finish()
    }
}
