package com.joker.nongda

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONObject

/**
 * 桌面小组件：一整块满矩形，三行（今天 / 课表与卡 / 电费）。
 *
 * 数据由 Flutter 侧通过 MethodChannel 写入 [WidgetStore]，这里只负责读和画。
 * 行与行之间的细线在 layout 里，不做嵌套卡片——RemoteViews 撑不起那层结构。
 */
class NongdaWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    companion object {
        fun refreshAll(context: Context) = WidgetTrigger.refresh(context)

        private fun buildViews(context: Context): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_nongda)
            val raw = WidgetStore.read(context)

            var today = "—"
            var nextName = "还没有课表数据"
            var nextMeta = "打开一次 App 就会同步"
            var week = "课表"
            var weekMeta = "未同步"
            var elecLabel = "电费"
            var elecMeta = "未绑定电表"
            var electric = "—"
            var card = "—"

            if (raw.isNotEmpty()) {
                runCatching {
                    val json = JSONObject(raw)
                    today = json.optString("today", today)
                    nextName = json.optString("nextName", nextName)
                    nextMeta = json.optString("nextMeta", nextMeta)
                    week = json.optString("week", week)
                    weekMeta = json.optString("weekMeta", weekMeta)
                    elecLabel = json.optString("elecLabel", elecLabel)
                    elecMeta = json.optString("elecMeta", elecMeta)
                    electric = json.optString("electricity", electric)
                    card = json.optString("card", card)
                }
            }

            views.setTextViewText(R.id.widget_today, today)
            views.setTextViewText(R.id.widget_next_name, nextName)
            views.setTextViewText(R.id.widget_next_meta, nextMeta)
            views.setTextViewText(R.id.widget_week, week)
            views.setTextViewText(R.id.widget_week_meta, weekMeta)
            views.setTextViewText(R.id.widget_elec_label, elecLabel)
            views.setTextViewText(R.id.widget_elec_meta, elecMeta)
            views.setTextViewText(R.id.widget_electric, electric)
            views.setTextViewText(R.id.widget_card, card)

            val launch = Intent(context, MainActivity::class.java)
            val pending = PendingIntent.getActivity(
                context,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            return views
        }
    }
}
