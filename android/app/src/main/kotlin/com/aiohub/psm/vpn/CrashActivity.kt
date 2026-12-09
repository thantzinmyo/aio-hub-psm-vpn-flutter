package com.aiohub.psm.vpn

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Color
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/**
 * Shown when the app crashes. Runs in its own process (":crash") so it
 * survives the main process being killed, and shows the full stack trace
 * so the user can screenshot it and send it to support.
 *
 * Plain Android Views only — no Compose — so it works even if the crash
 * is inside the Compose runtime itself.
 */
class CrashActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val crash = intent.getStringExtra(EXTRA_CRASH) ?: "No crash info available."

        val title = TextView(this).apply {
            text = "AIO HUB PSM — App crashed.\nPlease screenshot this screen and send it to support."
            textSize = 16f
            setTextColor(Color.WHITE)
            setPadding(24, 24, 24, 12)
        }
        val body = TextView(this).apply {
            text = crash
            textSize = 12f
            setTextColor(Color.parseColor("#FFD2D2"))
            setPadding(24, 12, 24, 24)
        }
        val copyBtn = Button(this).apply {
            text = "Copy crash report"
            setOnClickListener {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("aiohub-crash", crash))
                Toast.makeText(this@CrashActivity, "Copied", Toast.LENGTH_SHORT).show()
            }
        }
        val scroll = ScrollView(this).apply { addView(body) }
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#1A1A1A"))
            addView(title)
            addView(copyBtn)
            addView(
                scroll,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f
                )
            )
        }
        setContentView(layout)
    }

    companion object {
        const val EXTRA_CRASH = "crash"
    }
}
