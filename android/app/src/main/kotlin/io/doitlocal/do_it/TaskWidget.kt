package io.doitlocal.do_it

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.util.TypedValue
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.floor

class TaskWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != REFRESH) {
            super.onReceive(context, intent)
            return
        }
        updateAll(context)
        val pending = goAsync()
        val app = context.applicationContext
        DoItEngine.refresh(app) { message ->
            if (message != null) Toast.makeText(app, message, Toast.LENGTH_SHORT).show()
            pending.finish()
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        update(context, manager, ids)
        if (snapshot(context).optInt("version") != 3) DoItEngine.get(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        update(context, manager, intArrayOf(id))
    }

    companion object {
        const val ADD_TASK = "io.doitlocal.do_it.widget.ADD_TASK"
        private const val REFRESH = "io.doitlocal.do_it.widget.REFRESH"
        private const val DEFAULT_HEIGHT = 150f
        private val lightText = 0xff1c2025.toInt()
        private val darkText = 0xffe8eaed.toInt()
        private val lightMuted = 0xff50565f.toInt()
        private val darkMuted = 0xffbbc0c7.toInt()

        private fun preferences(context: Context) =
            context.getSharedPreferences("todo_widget", Context.MODE_PRIVATE)

        internal fun snapshot(context: Context) =
            JSONObject(preferences(context).getString("list", "{}") ?: "{}")

        internal data class Row(val id: Long, val title: String)

        internal fun rows(tasks: JSONArray?) = List(tasks?.length() ?: 0) { index ->
            val item = tasks!!.optJSONObject(index)
            if (item == null) Row(index.toLong(), tasks.optString(index))
            else Row(item.optString("id").take(15).toLongOrNull(16) ?: index.toLong(), item.optString("title"))
        }

        fun publish(context: Context, data: String) {
            preferences(context).edit().putString("list", data).apply()
            updateAll(context)
        }

        private fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            update(context, manager, manager.getAppWidgetIds(ComponentName(context, TaskWidget::class.java)))
        }

        @Suppress("DEPRECATION") // Older Android and large collections use a service-backed adapter.
        private fun update(context: Context, manager: AppWidgetManager, ids: IntArray) {
            if (ids.isEmpty()) return
            val data = snapshot(context)
            val tasks = rows(data.optJSONArray("tasks"))
            val mode = data.optString("mode", "system")
            val lightAccent = data.optInt("color", Color.rgb(57, 112, 0))
            val darkAccent = data.optInt("darkColor", Color.rgb(101, 198, 0))
            val category = if (data.isNull("category")) context.getString(R.string.todo_widget_name)
                else data.getString("category")
            val openApp = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            val tap = PendingIntent.getActivity(context, 0, openApp, PendingIntent.FLAG_IMMUTABLE)
            val rowTap = PendingIntent.getActivity(context, 2, openApp, PendingIntent.FLAG_MUTABLE)
            val add = PendingIntent.getActivity(
                context, 1, Intent(openApp).setAction(ADD_TASK), PendingIntent.FLAG_IMMUTABLE
            )
            val refresh = PendingIntent.getBroadcast(
                context, 0, Intent(context, TaskWidget::class.java).setAction(REFRESH), PendingIntent.FLAG_IMMUTABLE
            )

            val useService = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || tasks.size > 100
            val density = context.resources.displayMetrics.density
            val header = context.resources.getDimension(R.dimen.todo_widget_header_height) / density
            val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val launcher = context.packageManager.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.packageName
            // Vivo Home renders widget dp at 85% of the scale used for its size options.
            val layoutScale = if (launcher == "com.bbk.launcher2") 0.85f else 1f
            for (id in ids) {
                fun view(height: Float): RemoteViews {
                    val rowHeight = floor((height / layoutScale - header - 2f) / 3f).coerceAtLeast(24f)
                    return RemoteViews(context.packageName, R.layout.todo_widget).apply {
                        val background = when (mode) {
                            "light" -> R.drawable.todo_widget_light
                            "dark" -> R.drawable.todo_widget_dark
                            else -> R.drawable.todo_widget_background
                        }
                        setInt(android.R.id.background, "setBackgroundResource", background)
                        setTextViewText(R.id.widget_title, category)
                        themeColor(context, R.id.widget_title, "setTextColor", mode, lightAccent, darkAccent)
                        themeColor(context, R.id.widget_empty, "setTextColor", mode, lightMuted, darkMuted)
                        themeColor(context, R.id.widget_add, "setColorFilter", mode, lightMuted, darkMuted)
                        themeColor(context, R.id.widget_refresh, "setColorFilter", mode, lightMuted, darkMuted)
                        setOnClickPendingIntent(R.id.widget_title, tap)
                        setOnClickPendingIntent(R.id.widget_empty, tap)
                        setOnClickPendingIntent(R.id.widget_add, add)
                        setOnClickPendingIntent(R.id.widget_refresh, refresh)
                        setEmptyView(R.id.widget_list, R.id.widget_empty)
                        setPendingIntentTemplate(R.id.widget_list, rowTap)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !useService) {
                            val items = RemoteViews.RemoteCollectionItems.Builder()
                                .setViewTypeCount(1)
                                .setHasStableIds(true)
                            for (task in tasks) items.addItem(task.id, row(context, task.title, rowHeight, mode))
                            setRemoteAdapter(R.id.widget_list, items.build())
                        } else {
                            val intent = Intent(context, TaskWidgetService::class.java)
                                .setData(Uri.parse("doit://widget/$id/$rowHeight"))
                                .putExtra("rowHeight", rowHeight)
                            setRemoteAdapter(R.id.widget_list, intent)
                        }
                    }
                }

                val options = manager.getAppWidgetOptions(id)
                val heightOption = if (context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
                    AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                } else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT
                val height = options.getInt(heightOption, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)).toFloat()
                val sizes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES).orEmpty()
                } else emptyList()
                val views = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && sizes.isNotEmpty()) {
                    RemoteViews(sizes.associateWith { view(it.height) })
                } else view(if (height > 0) height else DEFAULT_HEIGHT)
                manager.updateAppWidget(id, views)
                if (useService) manager.notifyAppWidgetViewDataChanged(id, R.id.widget_list)
            }
        }

        private fun RemoteViews.themeColor(context: Context, id: Int, method: String, mode: String, light: Int, dark: Int) {
            if (mode == "system" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setColorInt(id, method, light, dark)
            } else {
                val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
                setInt(id, method, if (mode == "dark" || (mode == "system" && night == Configuration.UI_MODE_NIGHT_YES)) dark else light)
            }
        }

        internal fun row(context: Context, title: String, height: Float, mode: String) =
            RemoteViews(context.packageName, R.layout.todo_widget_row).apply {
                setTextViewText(R.id.widget_task, title)
                themeColor(context, R.id.widget_task, "setTextColor", mode, lightText, darkText)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setViewLayoutHeight(R.id.widget_task, height, TypedValue.COMPLEX_UNIT_DIP)
                }
                setOnClickFillInIntent(R.id.widget_row, Intent())
            }
    }
}

class TaskWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent) = object : RemoteViewsFactory {
        private val height = intent.getFloatExtra("rowHeight", 36f)
        private var tasks = emptyList<TaskWidget.Companion.Row>()
        private var mode = "system"

        override fun onCreate() = onDataSetChanged()

        override fun onDataSetChanged() {
            val snapshot = TaskWidget.snapshot(this@TaskWidgetService)
            tasks = TaskWidget.rows(snapshot.optJSONArray("tasks"))
            mode = snapshot.optString("mode", "system")
        }

        override fun getViewAt(position: Int) = tasks.getOrNull(position)?.let {
            TaskWidget.row(this@TaskWidgetService, it.title, height, mode)
        }

        override fun getCount() = tasks.size
        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount() = 1
        override fun getItemId(position: Int) = tasks.getOrNull(position)?.id ?: position.toLong()
        override fun hasStableIds() = true
        override fun onDestroy() = Unit
    }
}
