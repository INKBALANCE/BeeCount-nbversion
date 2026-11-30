package com.tntlikely.beecount

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.text.TextUtils
import org.json.JSONObject
import java.io.File

/**
 * C-0 探针：只采样、不记账。
 *
 * 目的：在真实设备上确认微信/支付宝的支付通知里到底有没有可解析的金额与商户，
 * 验证完再决定要不要做「通知监听自动入账」。所以在拿到样本之前，这里的任何解析
 * 结果都不写进账本，只落一个独立的采样文件，供调试页查看。
 *
 * 隐私边界（硬约束，改动时不要放宽）：
 * 1. 只有 [WHITELIST] 里的包名会被处理，其余通知在入口直接 return，
 *    不解析、不落盘、不打日志。系统给的是全量授权，过滤只能靠这里。
 * 2. 只取 title / text / 包名 / 时间，不碰 extras 里的图片、图标、模板。
 * 3. 正文截断到 [MAX_TEXT]，避免把整段聊天内容存下来。
 * 4. 数据只写应用私有目录，不上传；调试页可一键清空。
 * 5. 默认关闭，用户在设置页显式打开才生效。
 */
object NotificationProbe {
    /** 只监听这两个包。短信（验证码）等一律不在白名单内。 */
    private val WHITELIST = setOf(
        "com.tencent.mm",                    // 微信
        "com.eg.android.AlipayGphone",       // 支付宝
    )

    private const val PREFS = "notification_probe"
    private const val KEY_ENABLED = "enabled"
    private const val FILE_NAME = "notification_probe.jsonl"
    private const val MAX_RECORDS = 300
    private const val MAX_TEXT = 60

    /** 疑似支付通知的关键词；命中才进"已识别"，否则标为"已丢弃"但仍显示，便于观察误杀。 */
    private val PAY_HINTS = listOf(
        "支付", "付款", "收款", "已付", "消费", "转账", "退款",
        "¥", "￥", "元", "支付成功", "交易",
    )

    private val AMOUNT_REGEX = Regex("""(?:¥|￥)?\s*(\d{1,7}(?:\.\d{1,2})?)\s*元?""")

    // ---------- 状态 ----------

    /**
     * 系统是否真的把服务绑上了。
     *
     * "已授予通知使用权"只代表系统设置里勾了这个应用，不代表服务已连接——
     * 进程被清理、服务崩溃都会导致没连上，此时所有通知都收不到。
     * 只有 onListenerConnected 回调过才说明链路通了。
     */
    @Volatile
    private var connected = false

    fun markConnected(value: Boolean) {
        connected = value
    }

    fun isConnected(): Boolean = connected

    /** 自检：直接写一条记录，验证"写入 -> 读取"这段链路本身是否正常。 */
    fun selfTest(context: Context) {
        val record = JSONObject().apply {
            put("pkg", "self-test")
            put("title", "自检记录")
            put("text", "能看到这条说明落盘与读取正常")
            put("at", System.currentTimeMillis())
            put("amountFound", false)
            put("accepted", false)
        }
        append(context, record)
    }


    fun isEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_ENABLED, false)

    fun setEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
        if (enabled) requestRebind(context)
    }

    /** 是否已被授予"通知使用权"。 */
    fun isPermissionGranted(context: Context): Boolean {
        val flat = Settings.Secure.getString(
            context.contentResolver, "enabled_notification_listeners"
        ) ?: return false
        val component = ComponentName(context, NotificationProbeService::class.java)
        return flat.split(":").any {
            TextUtils.equals(ComponentName.unflattenFromString(it)?.flattenToString(),
                component.flattenToString())
        }
    }

    fun openPermissionSettings(context: Context) {
        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

    /** 授权后让系统立即绑定服务，不必等重启。 */
    fun requestRebind(context: Context) {
        try {
            NotificationListenerService.requestRebind(
                ComponentName(context, NotificationProbeService::class.java)
            )
        } catch (_: Exception) {
            // 未授权时会抛异常，忽略即可
        }
    }

    // ---------- 采样 ----------

    fun record(context: Context, sbn: StatusBarNotification) {
        if (!isEnabled(context)) return
        val pkg = sbn.packageName ?: return
        // 白名单之外的包名在这里就结束：不解析、不落盘
        if (pkg !in WHITELIST) return

        val extras = sbn.notification?.extras ?: return
        val title = firstNonEmpty(
            extras.getCharSequence(Notification.EXTRA_TITLE),
            extras.getCharSequence(Notification.EXTRA_TITLE_BIG),
        )
        val text = firstNonEmpty(
            extras.getCharSequence(Notification.EXTRA_TEXT),
            extras.getCharSequence(Notification.EXTRA_BIG_TEXT),
            extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT),
        )
        if (title.isEmpty() && text.isEmpty()) return

        val joined = "$title $text"
        val hasAmount = AMOUNT_REGEX.containsMatchIn(joined)
        val looksLikePayment = hasAmount || PAY_HINTS.any { joined.contains(it) }

        val record = JSONObject().apply {
            put("pkg", pkg)
            put("title", clip(title))
            put("text", clip(text))
            put("at", sbn.postTime)
            put("amountFound", hasAmount)
            put("accepted", looksLikePayment)
        }
        append(context, record)
    }

    private fun clip(value: String): String =
        if (value.length <= MAX_TEXT) value else value.substring(0, MAX_TEXT) + "…"

    private fun firstNonEmpty(vararg values: CharSequence?): String {
        for (value in values) {
            val text = value?.toString()?.trim().orEmpty()
            if (text.isNotEmpty()) return text
        }
        return ""
    }

    private fun append(context: Context, record: JSONObject) {
        try {
            val file = file(context)
            file.appendText(record.toString() + "\n")
            trimIfNeeded(file)
        } catch (_: Exception) {
            // 采样失败不能影响任何业务，静默即可
        }
    }

    private fun trimIfNeeded(file: File) {
        try {
            if (file.length() < 96 * 1024) return
            val lines = file.readLines().filter { it.isNotBlank() }
            if (lines.size <= MAX_RECORDS) return
            file.writeText(lines.takeLast(MAX_RECORDS).joinToString("\n") + "\n")
        } catch (_: Exception) {
        }
    }

    // ---------- 读取 ----------

    fun readRecords(context: Context): List<Map<String, Any?>> {
        val result = mutableListOf<Map<String, Any?>>()
        try {
            val file = file(context)
            if (!file.exists()) return result
            val lines = file.readLines().filter { it.isNotBlank() }
            for (line in lines.takeLast(MAX_RECORDS)) {
                try {
                    val json = JSONObject(line)
                    result.add(
                        mapOf(
                            "pkg" to json.optString("pkg"),
                            "title" to json.optString("title"),
                            "text" to json.optString("text"),
                            "at" to json.optLong("at"),
                            "amountFound" to json.optBoolean("amountFound"),
                            "accepted" to json.optBoolean("accepted"),
                        )
                    )
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
        }
        result.sortByDescending { (it["at"] as? Long) ?: 0L }
        return result
    }

    fun clearRecords(context: Context) {
        try {
            file(context).delete()
        } catch (_: Exception) {
        }
    }

    /** 供调试页展示的原始 JSONL，方便整段复制出来分析。 */
    fun exportText(context: Context): String {
        return try {
            val file = file(context)
            if (file.exists()) file.readText() else ""
        } catch (_: Exception) {
            ""
        }
    }

    fun stats(context: Context): Map<String, Any> {
        val records = readRecords(context)
        return mapOf(
            "total" to records.size,
            "accepted" to records.count { it["accepted"] == true },
            "withAmount" to records.count { it["amountFound"] == true },
        )
    }

    private fun file(context: Context) = File(context.filesDir, FILE_NAME)

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
