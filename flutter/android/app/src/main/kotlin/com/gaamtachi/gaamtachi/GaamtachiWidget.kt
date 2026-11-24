package com.gaamtachi.gaamtachi

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

private const val PREF = "home_widget"
private const val KEY_SCHEMA = "widget_schema_version"
private const val KEY_LOCALE = "widget_locale"
private const val KEY_SPECIES = "widget_species"
private const val KEY_MOOD = "widget_mood"
private const val KEY_PHRASE_ID = "widget_phrase_id"

class GaamtachiWidget : AppWidgetProvider() {

  override fun onReceive(context: Context, intent: Intent) {
    super.onReceive(context, intent)
    if (intent.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE) {
      updateWidgets(context)
    }
  }

  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray
  ) {
    updateWidgets(context)
  }

  fun updateWidgets(context: Context) {
    val prefs = context.getSharedPreferences(PREF, Context.MODE_PRIVATE)
    val schema = prefs.getInt(KEY_SCHEMA, 0)
    if (schema < 1) return // widget disabled

    val species = prefs.getString(KEY_SPECIES, "dog") ?: "dog"
    val mood = prefs.getString(KEY_MOOD, "happy") ?: "happy"
    val phraseId = prefs.getInt(KEY_PHRASE_ID, 0)

    val drawableRes = getPetDrawableRes(context, species, mood)
    val phrase = getPhrase(context, phraseId)

    val appWidgetManager = AppWidgetManager.getInstance(context.applicationContext)
    val componentName = ComponentName(context, GaamtachiWidget::class.java)
    val appWidgetIds = appWidgetManager.getAppWidgetIds(componentName)

    for (appWidgetId in appWidgetIds) {
      val views = RemoteViews(context.packageName, R.layout.gaamtachi_widget)
      views.setImageViewResource(R.id.widget_pet, drawableRes)
      views.setTextViewText(R.id.widget_phrase, phrase)

      // Tap opens the app
      val intent = Intent(Intent.ACTION_MAIN).apply {
        `package` = context.packageName
        component = android.content.ComponentName(
          context.packageName,
          "${context.packageName}.MainActivity"
        )
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
      }
      val pendingIntent = PendingIntent.getActivity(
        context, 0, intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
      )
      views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)

      appWidgetManager.updateAppWidget(appWidgetId, views)
    }
  }

  private fun getPetDrawableRes(context: Context, species: String, mood: String): Int {
    val name = "widget_pet_${if (species == "cat") "cat" else "dog"}_$mood"
    return context.resources.getIdentifier(name, "drawable", context.packageName)
      ?: context.resources.getIdentifier("widget_pet_dog_happy", "drawable", context.packageName)
      ?: 0
  }

  private fun getPhrase(context: Context, phraseId: Int): String {
    val res = context.resources
    val arrayId = res.getIdentifier("widget_phrases", "array", context.packageName)
    if (arrayId != 0) {
      val array = res.getStringArray(arrayId)
      if (phraseId in array.indices) return array[phraseId]
    }
    return "Your pet says hi"
  }
}
