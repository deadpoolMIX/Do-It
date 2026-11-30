package io.doitlocal.do_it

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

internal object DoItEngine {
    private var engine: FlutterEngine? = null
    private lateinit var widget: MethodChannel
    private lateinit var widgetAdd: MethodChannel
    private var refreshing = false
    var drawerGesture = false
        private set
    var onDrawerGestureChanged: (() -> Unit)? = null

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val instance = FlutterEngine(app)
        val messenger = instance.dartExecutor.binaryMessenger
        BackupJob.register(app, messenger)
        widgetAdd = MethodChannel(messenger, "doit/widget_add")
        widget = MethodChannel(messenger, "doit/widget")
        widget.setMethodCallHandler { call, result ->
            when (call.method) {
                "dataDirectory" -> result.success(app.filesDir.path)
                "updateWidget" -> {
                    TaskWidget.publish(app, call.arguments as String)
                    result.success(null)
                }
                "drawerGesture" -> {
                    drawerGesture = call.arguments == true
                    onDrawerGestureChanged?.invoke()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        instance.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = instance
        return instance
    }

    fun addTask(context: Context) {
        get(context)
        widgetAdd.invokeMethod("add", null)
    }

    fun refresh(context: Context, finish: (String?) -> Unit) {
        if (refreshing) {
            finish(null)
            return
        }
        val handler = Handler(Looper.getMainLooper())
        var finished = false
        fun complete(message: String) {
            if (finished) return
            finished = true
            refreshing = false
            handler.removeCallbacksAndMessages(null)
            finish(message)
        }

        refreshing = true
        handler.postDelayed({ complete("同步超时，请再次刷新") }, 20_000)
        try {
            get(context)
            widget.invokeMethod("refresh", null, object : MethodChannel.Result {
                override fun success(result: Any?) = complete(result as? String ?: "待办已刷新")
                override fun error(code: String, message: String?, details: Any?) = complete("刷新失败，请重试")
                override fun notImplemented() = complete("刷新失败，请重试")
            })
        } catch (_: Exception) {
            complete("刷新失败，请重试")
        }
    }
}
