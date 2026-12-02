package studio.livingatlas.crossplatform

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.webkit.WebView
import androidx.activity.OnBackPressedCallback
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResult
import app.tauri.annotation.ActivityCallback
import app.tauri.annotation.Command
import app.tauri.annotation.InvokeArg
import app.tauri.annotation.TauriPlugin
import app.tauri.plugin.Invoke
import app.tauri.plugin.JSObject
import app.tauri.plugin.Plugin
import java.io.File

@InvokeArg
class AtlasExportArgs {
    lateinit var source: String
    lateinit var name: String
    lateinit var mime: String
}

@TauriPlugin
class AtlasFiles(private val activity: Activity) : Plugin(activity) {
    override fun load(webView: WebView) {
        val host = activity as ComponentActivity
        val dispatcher = host.onBackPressedDispatcher
        dispatcher.addCallback(host, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                webView.evaluateJavascript(
                    "window.dispatchEvent(new Event('atlas-system-back', {cancelable:true}))"
                ) { unhandled ->
                    if (unhandled != "false") {
                        isEnabled = false
                        try { dispatcher.onBackPressed() } finally { isEnabled = true }
                    }
                }
            }
        })
    }

    @Command
    fun openTokenPage(invoke: Invoke) {
        try {
            val page = Uri.parse("https://github.com/settings/personal-access-tokens/new")
            activity.startActivity(Intent(Intent.ACTION_VIEW, page))
            invoke.resolve()
        } catch (e: android.content.ActivityNotFoundException) {
            invoke.reject("No browser available")
        }
    }

    @Command
    fun export(invoke: Invoke) {
        val args = invoke.parseArgs(AtlasExportArgs::class.java)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = args.mime
            putExtra(Intent.EXTRA_TITLE, args.name)
        }
        startActivityForResult(invoke, intent, "exportResult")
    }

    @ActivityCallback
    fun exportResult(invoke: Invoke, result: ActivityResult) {
        val uri = result.data?.data
        if (result.resultCode != Activity.RESULT_OK || uri == null) {
            invoke.resolve(JSObject().put("path", ""))
            return
        }
        Thread {
            try {
                val args = invoke.parseArgs(AtlasExportArgs::class.java)
                val file = File(args.source).canonicalFile
                val staging = File(activity.applicationInfo.dataDir, "staging").canonicalFile
                check(file.isFile && file.path.startsWith(staging.path + File.separator))
                val output = activity.contentResolver.openOutputStream(uri, "wt")
                    ?: error("Could not open export destination")
                output.use { destination -> file.inputStream().use { it.copyTo(destination) } }
                invoke.resolve(JSObject().put("path", uri.toString()))
            } catch (e: Exception) {
                invoke.reject(e.message ?: "Could not write export")
            }
        }.start()
    }
}
