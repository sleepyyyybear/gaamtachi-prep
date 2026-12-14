package com.gaamtachi.gaamtachi

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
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

    val petBitmap = createPetBitmap(species, mood)
    val phrase = getPhrase(context, phraseId)

    val appWidgetManager = AppWidgetManager.getInstance(context.applicationContext)
    val componentName = ComponentName(context, GaamtachiWidget::class.java)
    val appWidgetIds = appWidgetManager.getAppWidgetIds(componentName)

    for (appWidgetId in appWidgetIds) {
      val views = RemoteViews(context.packageName, R.layout.gaamtachi_widget)
      views.setImageViewBitmap(R.id.widget_pet, petBitmap)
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

  private fun createPetBitmap(species: String, mood: String): Bitmap {
    val bitmap = Bitmap.createBitmap(180, 180, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap).apply { translate(-30f, -10f) }
    val ear = Color.rgb(227, 164, 104)
    val face = Color.rgb(255, 241, 220)
    val blush = Color.rgb(247, 183, 163)
    val ink = Color.rgb(43, 30, 26)
    val mouth = Color.rgb(184, 71, 63)
    val nose = Color.rgb(232, 143, 143)
    val isCat = species == "cat"

    fun fill(color: Int, alpha: Int = 255) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
      this.color = color
      this.alpha = alpha
    }
    fun stroke(color: Int, width: Float) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
      this.color = color
      style = Paint.Style.STROKE
      strokeWidth = width
      strokeCap = Paint.Cap.ROUND
      strokeJoin = Paint.Join.ROUND
    }
    fun oval(cx: Float, cy: Float, rx: Float, ry: Float, paint: Paint) {
      canvas.drawOval(RectF(cx - rx, cy - ry, cx + rx, cy + ry), paint)
    }
    fun triangle(ax: Float, ay: Float, bx: Float, by: Float, cx: Float, cy: Float, paint: Paint) {
      val path = Path().apply {
        moveTo(ax, ay)
        lineTo(bx, by)
        lineTo(cx, cy)
        close()
      }
      canvas.drawPath(path, paint)
    }

    if (isCat) {
      triangle(58f, 72f, 46f, 16f, 100f, 48f, fill(ear))
      triangle(62f, 60f, 55f, 33f, 84f, 50f, fill(blush))
      triangle(182f, 72f, 194f, 16f, 140f, 48f, fill(ear))
      triangle(178f, 60f, 185f, 33f, 156f, 50f, fill(blush))
    } else {
      for (left in listOf(true, false)) {
        canvas.save()
        canvas.translate(if (left) 62f else 178f, 86f)
        canvas.rotate(if (left) 24f else -24f)
        canvas.drawOval(RectF(-22f, -40f, 22f, 40f), fill(ear))
        canvas.restore()
      }
    }

    canvas.drawCircle(120f, 104f, 70f, fill(face))
    canvas.drawCircle(58f, 124f, 15f, fill(face))
    canvas.drawCircle(182f, 124f, 15f, fill(face))
    canvas.drawCircle(110f, 36f, 9f, fill(face))
    canvas.drawCircle(123f, 31f, 10f, fill(face))
    canvas.drawCircle(134f, 38f, 8f, fill(face))

    if (isCat) {
      val whiskers = Path().apply {
        moveTo(120f, 52f)
        lineTo(120f, 64f)
        moveTo(108f, 54f)
        lineTo(111f, 65f)
        moveTo(132f, 54f)
        lineTo(129f, 65f)
      }
      canvas.drawPath(whiskers, stroke(ear, 5f))
    }

    val eyeX = if (isCat) 28f else 26f
    val eyeY = if (isCat) 106f else 104f
    val leftEye = 120f - eyeX
    val rightEye = 120f + eyeX
    val cheekY = if (isCat) 126f else 124f
    val cheekX = if (isCat) 44f else 42f
    oval(120f - cheekX, cheekY, 9f, 9f, fill(blush, 191))
    oval(120f + cheekX, cheekY, 9f, 9f, fill(blush, 191))

    if (mood == "happy") {
      for (x in listOf(leftEye, rightEye)) {
        val eye = Path().apply {
          moveTo(x - 9f, eyeY + 4f)
          quadTo(x, eyeY - 10f, x + 9f, eyeY + 4f)
        }
        canvas.drawPath(eye, stroke(ink, 5f))
      }
    } else {
      oval(leftEye, eyeY, 9f, 11f, fill(ink))
      oval(rightEye, eyeY, 9f, 11f, fill(ink))
      canvas.drawCircle(leftEye + 3f, eyeY - 4f, 3.5f, fill(Color.WHITE))
      canvas.drawCircle(rightEye + 3f, eyeY - 4f, 3.5f, fill(Color.WHITE))
      if (mood == "waiting") {
        for (x in listOf(leftEye, rightEye)) {
          val brow = Path().apply {
            moveTo(x - 10f, eyeY - 16f)
            quadTo(x, eyeY - 20f, x + 10f, eyeY - 15f)
          }
          canvas.drawPath(brow, stroke(ink, 3.5f))
        }
      }
    }

    if (isCat) {
      triangle(114f, 120f, 126f, 120f, 120f, 128f, fill(nose))
      when (mood) {
        "waiting" -> oval(120f, 138f, 5f, 4f, fill(ink))
        "happy" -> {
          val smile = Path().apply {
            moveTo(106f, 130f)
            quadTo(120f, 150f, 134f, 130f)
            close()
          }
          canvas.drawPath(smile, fill(mouth))
        }
        else -> {
          val smile = Path().apply {
            moveTo(110f, 133f)
            quadTo(120f, 149f, 130f, 133f)
            close()
          }
          canvas.drawPath(smile, fill(mouth))
        }
      }
    } else {
      oval(120f, 122f, 11f, 8f, fill(ink))
      if (mood == "waiting") {
        oval(120f, 138f, 5f, 4f, fill(ink))
      } else {
        val smile = Path().apply {
          moveTo(104f, 133f)
          quadTo(120f, 159f, 136f, 133f)
          close()
        }
        canvas.drawPath(smile, fill(mouth))
        oval(120f, 146f, 8f, 6f, fill(Color.rgb(242, 140, 140)))
      }
    }

    return bitmap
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
