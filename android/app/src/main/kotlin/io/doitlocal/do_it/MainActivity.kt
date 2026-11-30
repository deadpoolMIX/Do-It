package io.doitlocal.do_it

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.graphics.Rect
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.WindowInsets
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var bell: MediaPlayer? = null
    private var bellSource: String? = null
    private var audioSelection: MethodChannel.Result? = null
    private var backupSelection: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context) = DoItEngine.get(context)

    override fun shouldDestroyEngineWithHost() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleWidgetLaunch(intent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.decorView.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                updateDrawerGestureExclusion()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleWidgetLaunch(intent)
    }

    private fun handleWidgetLaunch(intent: Intent) {
        if (intent.action != TaskWidget.ADD_TASK) return
        intent.action = Intent.ACTION_MAIN
        DoItEngine.addTask(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DoItEngine.onDrawerGestureChanged = ::updateDrawerGestureExclusion
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "doit/platform")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "bell" -> {
                        try {
                            playBell(call.argument("path"), call.argument("preset"), (call.argument<Double>("volume") ?: 0.4).toFloat())
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("audio", error.message, null)
                        }
                    }
                    "chooseBell" -> {
                        if (audioSelection != null) {
                            result.success(null)
                        } else {
                            audioSelection = result
                            try {
                                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    type = "audio/*"
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                }, AUDIO_REQUEST)
                            } catch (error: Exception) {
                                audioSelection = null
                                result.error("audio", error.message, null)
                            }
                        }
                    }
                    "backupFile" -> chooseBackup(false, result)
                    "chooseBackupFolder" -> chooseBackup(true, result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        DoItEngine.onDrawerGestureChanged = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "doit/platform")
            .setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun chooseBackup(folder: Boolean, result: MethodChannel.Result) {
        if (backupSelection != null) {
            result.success(null)
            return
        }
        backupSelection = result
        try {
            if (folder) {
                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }, BACKUP_FOLDER_REQUEST)
            } else {
                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                }, BACKUP_REQUEST)
            }
        } catch (error: Exception) {
            backupSelection = null
            result.error("backup", error.message, null)
        }
    }

    @Suppress("DEPRECATION") // API 29 exposes the status inset through systemWindowInsetTop.
    private fun updateDrawerGestureExclusion() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val view = window.decorView
        if (!DoItEngine.drawerGesture || view.height == 0) {
            view.systemGestureExclusionRects = emptyList()
            return
        }
        val insets = view.rootWindowInsets
        val top = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            insets?.getInsets(WindowInsets.Type.statusBars())?.top ?: 0
        } else {
            insets?.systemWindowInsetTop ?: 0
        }
        val density = resources.displayMetrics.density
        val width = (64 * density).toInt().coerceAtMost(view.width)
        val bottom = (top + (195 * density).toInt()).coerceAtMost(view.height)
        // Android limits each side to 200dp of excluded vertical space.
        view.systemGestureExclusionRects = if (top < bottom) {
            listOf(Rect(0, top, width, bottom))
        } else {
            emptyList()
        }
    }

    private fun playBell(path: String?, preset: String?, volume: Float) {
        val asset = when (preset) {
            "bright" -> "assets/chime_bright.wav"
            "soft" -> "assets/chime_soft.wav"
            else -> "assets/bell.wav"
        }
        val source = path ?: asset
        if (bell == null || bellSource != source) {
            bell?.release()
            bell = null
            val audio = MediaPlayer()
            try {
                if (path == null) {
                    val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
                    assets.openFd(key).use {
                        audio.setDataSource(it.fileDescriptor, it.startOffset, it.length)
                    }
                } else {
                    audio.setDataSource(path)
                }
                audio.prepare()
                bell = audio
                bellSource = source
            } catch (error: Exception) {
                audio.release()
                throw error
            }
        }
        bell?.apply {
            setVolume(volume, volume)
            seekTo(0)
            start()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == BACKUP_REQUEST || requestCode == BACKUP_FOLDER_REQUEST) {
            val selection = backupSelection ?: return
            backupSelection = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                selection.success(null)
                return
            }
            try {
                if (requestCode == BACKUP_FOLDER_REQUEST) {
                    val access = data.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    check(access and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0)
                    contentResolver.takePersistableUriPermission(uri, access)
                    val id = DocumentsContract.getTreeDocumentId(uri)
                    val folder = DocumentsContract.buildDocumentUriUsingTree(uri, id)
                    val label = if (uri.authority == "com.android.externalstorage.documents") {
                        id.replaceFirst("primary:", "内部存储/")
                    } else {
                        contentResolver.query(folder, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                            ?.use { rows -> if (rows.moveToFirst()) rows.getString(0) else null } ?: id
                    }
                    selection.success(mapOf("path" to uri.toString(), "label" to label))
                } else {
                    val source = contentResolver.openInputStream(uri) ?: error("无法打开备份文件")
                    selection.success(source.use { it.readBytes() })
                }
            } catch (error: Exception) {
                selection.error("backup", error.message, null)
            }
            return
        }
        if (requestCode != AUDIO_REQUEST) return
        val result = audioSelection ?: return
        audioSelection = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { rows: Cursor -> if (rows.moveToFirst()) rows.getString(0) else null }
                ?: "自定义提示音"
            val extension = name.substringAfterLast('.', "").takeIf { it.matches(Regex("[A-Za-z0-9]{1,10}")) }
            val folder = File(filesDir, "audio").apply { mkdirs() }
            val saved = File.createTempFile("chime-", extension?.let { ".$it" } ?: ".audio", folder)
            val content = contentResolver.openInputStream(uri) ?: error("无法打开音频")
            content.use { input -> saved.outputStream().use { input.copyTo(it) } }
            result.success(mapOf("path" to saved.path, "name" to name))
        } catch (error: Exception) {
            result.error("audio", error.message, null)
        }
    }

    override fun onDestroy() {
        bell?.release()
        bell = null
        super.onDestroy()
    }

    companion object {
        private const val AUDIO_REQUEST = 223
        private const val BACKUP_REQUEST = 224
        private const val BACKUP_FOLDER_REQUEST = 225
    }
}
