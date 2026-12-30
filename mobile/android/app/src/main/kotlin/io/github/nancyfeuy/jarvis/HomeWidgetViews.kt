package io.github.nancyfeuy.jarvis

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Paint
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

/** Draws a widget for its height. Its width does not matter: long texts end in dots. */
abstract class HomeWidget : AppWidgetProvider() {
    protected abstract fun draw(context: Context, snapshot: WidgetSnapshot?, height: Float): RemoteViews

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        HomeWidgets.refresh(context)

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) = update(context, manager, id, HomeWidgets.snapshot(context))

    override fun onDisabled(context: Context) = HomeWidgets.refresh(context)

    fun update(context: Context, manager: AppWidgetManager, id: Int, snapshot: WidgetSnapshot?) {
        val options = manager.getAppWidgetOptions(id)
        fun drawFor(option: String): RemoteViews {
            val height = options.getInt(option).takeIf { it > 0 } ?: UNKNOWN_HEIGHT
            return draw(context, snapshot, height.toFloat())
        }
        manager.updateAppWidget(
            id,
            RemoteViews(
                drawFor(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT),
                drawFor(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT),
            ),
        )
    }

    protected fun views(context: Context, layout: Int) = RemoteViews(context.packageName, layout)

    /** Height of a line of text in the size of text that the user chose. */
    protected fun lineHeight(context: Context, sp: Float): Float {
        val metrics = context.resources.displayMetrics
        return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, metrics) * 1.35f /
            metrics.density
    }

    protected fun RemoteViews.setTextOrHide(id: Int, text: String) {
        setTextViewText(id, text)
        setViewVisibility(id, if (text.isEmpty()) View.GONE else View.VISIBLE)
    }

    protected fun RemoteViews.setIconColors(
        context: Context,
        icon: Int,
        circle: Int,
        colors: IconColors,
    ) {
        setColor(context, icon, colors.icon, colors.nightIcon)
        setColor(context, circle, colors.circle, colors.nightCircle)
    }

    private fun RemoteViews.setColor(context: Context, id: Int, day: Int, night: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setColorInt(id, "setColorFilter", day, night)
            return
        }
        // Follows a change of the design only with the next update. Icon and circle change
        // together, so the icon can always be seen.
        val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val isNight = mode == Configuration.UI_MODE_NIGHT_YES
        setInt(id, "setColorFilter", if (isNight) night else day)
    }

    protected companion object {
        const val UNKNOWN_HEIGHT = 110
        const val TOUCH_HEIGHT = 48f

        /** Share of its line height that a text needs at least. */
        const val TIGHT = 0.9f
    }
}

/** The date, the next class, the nearest task, the workout of the day, and a microphone. */
class TodayWidget : HomeWidget() {
    override fun draw(context: Context, snapshot: WidgetSnapshot?, height: Float): RemoteViews {
        val views = views(context, R.layout.widget_today)
        val message = snapshot?.message ?: if (snapshot == null) {
            context.getString(R.string.widget_empty)
        } else {
            null
        }
        views.setTextViewText(R.id.title, snapshot?.frame?.optString("day")?.ifEmpty { null } ?: "JARVIS")
        views.setOnClickPendingIntent(
            android.R.id.background,
            HomeWidgetsChannel.open(context, "today"),
        )
        views.setOnClickPendingIntent(R.id.speak, speak(context))
        snapshot?.accentColors?.let {
            views.setIconColors(context, R.id.speak_icon, R.id.speak_circle, it)
            views.setContentDescription(R.id.speak, snapshot.text("speak"))
        }

        views.removeAllViews(R.id.rows)
        val rows = if (message == null) snapshot!!.frame.getJSONArray("rows").objects() else emptyList()
        val textHeight = lineHeight(context, 16f) + lineHeight(context, 14f)
        val space = height - HEADER_HEIGHT
        val room = (space / maxOf(TOUCH_HEIGHT, textHeight)).toInt().coerceAtLeast(1)
        for (row in rows.take(room)) {
            views.addView(R.id.rows, drawRow(context, row, hasSubtitle = space >= textHeight * TIGHT))
        }
        views.setTextOrHide(
            R.id.message,
            message ?: if (rows.isEmpty()) snapshot!!.text("nothing") else "",
        )
        return views
    }

    private fun speak(context: Context) = PendingIntent.getActivity(
        context,
        0,
        Intent(context, QuickVoiceActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun drawRow(context: Context, row: JSONObject, hasSubtitle: Boolean) =
        views(context, R.layout.widget_row).apply {
            setImageViewResource(
                R.id.icon,
                when (row.getString("icon")) {
                    "class" -> R.drawable.ic_class
                    "workout" -> R.drawable.ic_workout
                    else -> R.drawable.ic_task
                },
            )
            setIconColors(context, R.id.icon, R.id.circle, IconColors(row.getJSONArray("colors")))
            setTextViewText(R.id.title, row.getString("title"))
            setTextOrHide(R.id.subtitle, if (hasSubtitle) row.getString("subtitle") else "")
            setOnClickPendingIntent(
                R.id.row,
                HomeWidgetsChannel.open(context, row.getString("page")),
            )
        }

    private companion object {
        /** With the space around the content. */
        const val HEADER_HEIGHT = 64f
    }
}

class NextClassWidget : HomeWidget() {
    override fun draw(context: Context, snapshot: WidgetSnapshot?, height: Float): RemoteViews {
        val views = views(context, R.layout.widget_next_class)
        views.setOnClickPendingIntent(
            android.R.id.background,
            HomeWidgetsChannel.open(context, "classes"),
        )
        val small = lineHeight(context, 14f)
        val space = height - 8
        val next = snapshot?.frame?.optJSONObject("class")
        if (snapshot == null || next == null) {
            val message = when {
                snapshot == null -> context.getString(R.string.widget_empty)
                else -> snapshot.message ?: snapshot.text("no_class")
            }
            val hasHeading = space >= 3 * small
            views.setTextOrHide(
                R.id.heading,
                if (hasHeading) snapshot?.text("next_class").orEmpty() else "",
            )
            for (id in listOf(R.id.name, R.id.time, R.id.place)) {
                views.setTextOrHide(id, "")
            }
            views.setTextOrHide(R.id.message, message)
            views.setInt(R.id.message, "setMaxLines", (space / small).toInt().coerceIn(1, 3))
            return views
        }
        // What matters least leaves first when there is little room.
        val name = lineHeight(context, 18f)
        val hasTime = space >= (name + small) * TIGHT
        var room = space - name - small
        fun fits(needed: Float): Boolean {
            val isRoom = room >= needed
            if (isRoom) {
                room -= needed
            }
            return isRoom
        }
        val hasPlace = fits(small)
        val hasHeading = fits(small + 6)
        val hasLongName = fits(name)
        views.setTextOrHide(
            R.id.heading,
            if (hasHeading) next.optString("heading").ifEmpty { snapshot.text("next_class") } else "",
        )
        val time = next.getString("time")
        val title = next.getString("name")
        views.setTextOrHide(R.id.name, if (hasTime) title else "$time · $title")
        views.setTextViewTextSize(R.id.name, TypedValue.COMPLEX_UNIT_SP, if (hasTime) 18f else 14f)
        views.setInt(R.id.name, "setMaxLines", if (hasLongName) 2 else 1)
        views.setTextOrHide(R.id.time, if (hasTime) time else "")
        views.setTextOrHide(R.id.place, if (hasPlace) next.getString("place") else "")
        views.setTextOrHide(R.id.message, "")
        return views
    }
}

/** The to-dos of now with circles that can be ticked. */
class TodoWidget : HomeWidget() {
    override fun draw(context: Context, snapshot: WidgetSnapshot?, height: Float): RemoteViews {
        val views = views(context, R.layout.widget_todo)
        val open = HomeWidgetsChannel.open(context, "todos")
        views.setOnClickPendingIntent(android.R.id.background, open)
        views.removeAllViews(R.id.rows)
        val todos = snapshot?.todos.orEmpty()
        val rowHeight = maxOf(TOUCH_HEIGHT, lineHeight(context, 16f))
        val room = ((height - 24 - lineHeight(context, 14f)) / rowHeight).toInt().coerceAtLeast(1)
        val ticks = HomeWidgets.ticks(context)
        for (todo in todos.take(room)) {
            views.addView(R.id.rows, drawRow(context, snapshot!!, todo, todo.getString("id") in ticks))
        }
        val hidden = todos.size - room
        val title = snapshot?.text("todos").orEmpty()
        views.setTextOrHide(
            R.id.title,
            if (hidden > 0) "$title · $hidden ${snapshot!!.text("more")}" else title,
        )
        views.setTextOrHide(
            R.id.message,
            when {
                snapshot == null -> context.getString(R.string.widget_empty)
                snapshot.todos == null -> snapshot.message.orEmpty()
                todos.isEmpty() -> snapshot.text("no_todos")
                else -> ""
            },
        )
        return views
    }

    private fun drawRow(
        context: Context,
        snapshot: WidgetSnapshot,
        todo: JSONObject,
        isTicked: Boolean,
    ) = views(context, R.layout.widget_todo_row).apply {
        val title = todo.getString("title")
        setTextViewText(R.id.title, title)
        if (isTicked) {
            setViewVisibility(R.id.ring, View.GONE)
            setViewVisibility(R.id.done, View.VISIBLE)
            snapshot.accentColors?.let {
                setIconColors(context, R.id.done_icon, R.id.done_circle, it)
            }
            setInt(
                R.id.title,
                "setPaintFlags",
                Paint.STRIKE_THRU_TEXT_FLAG or Paint.ANTI_ALIAS_FLAG,
            )
        }
        setContentDescription(
            R.id.check,
            "${snapshot.text(if (isTicked) "reopen" else "finish")}: $title",
        )
        setOnClickPendingIntent(R.id.check, HomeWidgetReceiver.tick(context, todo.getString("id")))
        setOnClickPendingIntent(R.id.title, HomeWidgetsChannel.open(context, "todos"))
    }
}
