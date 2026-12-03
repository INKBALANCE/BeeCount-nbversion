package com.tntlikely.beecount

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.text.TextUtils
import org.json.JSONObject
import java.io.File

/**
 * 通知采样与队列。
 *
 * 隐私约束：只处理用户在设置页勾选过的包名，其余在入口直接 return（不解析、不落盘）。
 * 只取 title/text/包名/时间，正文截断，数据留在私有目录。
 */
object NotificationProbe {
    /** 默认只监听这两个包；用户可在「允许监听的 App」里增减（如加入银行 App）。 */
    private val DEFAULT_ALLOWED = setOf(
        "com.tencent.mm",                    // 微信
        "com.eg.android.AlipayGphone",       // 支付宝
    )

    private const val PREFS = "notification_probe"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_ALLOWED = "allowed_packages"
    private const val FILE_NAME = "notification_probe.jsonl"
    private const val MAX_RECORDS = 300
    private const val MAX_TEXT = 60

    /** 疑似支付通知的关键词；命中才进"已识别"，否则标为"已丢弃"但仍显示，便于观察误杀。 */
    private val PAY_HINTS = listOf(
        "支付", "付款", "收款", "已付", "消费", "转账", "退款",
        "¥", "￥", "元", "支付成功", "交易",
    )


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

    /** 最近一次收到通知的时间。兜住"进程被冻结后回调不再触发"导致的假未连接。 */
    @Volatile
    private var lastEventAt: Long = 0L

    private const val LIVENESS_WINDOW_MS = 10 * 60 * 1000L

    fun markConnected(value: Boolean) {
        connected = value
        LoggerPlugin.info("NotificationProbe", if (value) "监听服务已连接" else "监听服务已断开")
    }

    /**
     * 连接状态 = 回调标记 或 最近 10 分钟收到过通知。
     * 只信回调标记会假阴性：鸿蒙冻结进程后系统侧绑定仍在，恢复时
     * onListenerConnected 不会重新触发，标记永远 false。
     */
    fun isConnected(): Boolean {
        if (connected) return true
        return lastEventAt > 0 && System.currentTimeMillis() - lastEventAt < LIVENESS_WINDOW_MS
    }

    fun lastEventTimestamp(): Long = lastEventAt

    /** 主动请求系统重新绑定。返回是否调用成功（不代表立即连上）。 */
    fun rebind(context: Context, reason: String): Boolean {
        return try {
            NotificationListenerService.requestRebind(
                ComponentName(context, NotificationProbeService::class.java)
            )
            LoggerPlugin.info("NotificationProbe", "requestRebind 成功（$reason）")
            true
        } catch (e: Exception) {
            LoggerPlugin.warning("NotificationProbe", "requestRebind 失败（$reason）：${e.message}")
            false
        }
    }

    /** 诊断信息，日志与界面共用。 */
    fun diagnostics(context: Context): Map<String, Any?> = mapOf(
        // callbackConnected 只反映 onListenerConnected 回调，不掺"最近有通知"
        // 的兜底——界面要靠它区分"真的连着"和"看着像连着"。
        "callbackConnected" to connected,
        "connected" to isConnected(),
        "permission" to isPermissionGranted(context),
        "enabled" to isEnabled(context),
        "lastEventAt" to lastEventAt,
        "allowedCount" to allowedPackages(context).size,
    )

    /** 当前允许监听的包名集合；从未设置过时返回默认值。 */
    fun allowedPackages(context: Context): Set<String> {
        val saved = prefs(context).getStringSet(KEY_ALLOWED, null)
        return saved?.toSet() ?: DEFAULT_ALLOWED
    }

    fun setAllowedPackages(context: Context, packages: Set<String>) {
        prefs(context).edit().putStringSet(KEY_ALLOWED, packages.toSet()).apply()
    }

    fun resetAllowedPackages(context: Context) {
        prefs(context).edit().remove(KEY_ALLOWED).apply()
    }

    /**
     * 列出可勾选的应用（有启动图标的，即用户能正常打开的 App）。
     *
     * 不硬编码银行包名：各银行包名不统一且随版本变化，让用户自己勾选更稳，
     * 隐私边界也更清晰（用户明确决定把哪个 App 的通知交给本应用处理）。
     */
    fun installedApps(context: Context): List<Map<String, Any?>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val allowed = allowedPackages(context)
        val seen = mutableSetOf<String>()
        val out = mutableListOf<Map<String, Any?>>()
        for (info in pm.queryIntentActivities(intent, 0)) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (!seen.add(pkg)) continue
            val appInfo = try {
                pm.getApplicationInfo(pkg, 0)
            } catch (_: Exception) {
                null
            }
            val label = try {
                appInfo?.let { pm.getApplicationLabel(it).toString() } ?: pkg
            } catch (_: Exception) {
                pkg
            }
            val system = appInfo != null &&
                (appInfo.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) != 0
            out.add(
                mapOf(
                    "packageName" to pkg,
                    "label" to label,
                    "system" to system,
                    "allowed" to allowed.contains(pkg),
                )
            )
        }
        return out.sortedBy { (it["label"] as? String)?.lowercase() ?: "" }
    }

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
        if (enabled) rebind(context, "启用采集")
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

    // ---------- 采样 ----------

    fun record(context: Context, sbn: StatusBarNotification) {
        if (!isEnabled(context)) return
        val pkg = sbn.packageName ?: return
        // 用户白名单之外的包名在这里就结束：不解析、不落盘
        if (pkg !in allowedPackages(context)) return
        lastEventAt = sbn.postTime.takeIf { it > 0 } ?: System.currentTimeMillis()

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

        val joined = "$title $text"
        // 银行/支付 App 出于安全，后台时可能只发占位文案（正文为空），
        // 这种情况要单独标记出来，否则用户会以为"没收到"
        val emptyContent = title.isBlank() && text.isBlank()

        // 结构化解析放在 NotificationParser，规则全部来自真实样本
        val parsed = NotificationParser.parse(title, text)
        val hasAmount = parsed.amount != null
        val looksLikePayment = hasAmount || PAY_HINTS.any { joined.contains(it) }

        val record = JSONObject().apply {
            // 唯一 id：Dart 侧入账成功后按 id 把这条从日志里删掉
            put("id", java.util.UUID.randomUUID().toString())
            put("pkg", pkg)
            // 应用名用系统标签（"中国银行"），比硬编码包名映射准
            put("appLabel", appLabel(context, pkg))
            put("title", clip(title))
            put("text", clip(text))
            put("at", sbn.postTime)
            put("amountFound", hasAmount)
            put("accepted", looksLikePayment)
            put("channel", sbn.notification?.channelId ?: "")
            put("empty", emptyContent)
            // 解析结果（供调试页核对准确率，也是后续自动入账的输入）
            put("amount", parsed.amount)
            put("direction", parsed.direction)
            put("cardTail", parsed.cardTail)
            put("channelHint", parsed.channelHint)
            put("folded", parsed.foldedCount)
            put("cleaned", clip(parsed.cleanedText))
        }
        append(context, record)

        LoggerPlugin.debug(
            "NotificationProbe",
            "解析 $pkg 金额=${parsed.amount} 方向=${parsed.direction} 卡=${parsed.cardTail} 渠道=${parsed.channelHint}"
        )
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
                            "id" to json.optString("id"),
                            "pkg" to json.optString("pkg"),
                            "appLabel" to json.optString("appLabel"),
                            "title" to json.optString("title"),
                            "text" to json.optString("text"),
                            "at" to json.optLong("at"),
                            "amountFound" to json.optBoolean("amountFound"),
                            "accepted" to json.optBoolean("accepted"),
                            "channel" to json.optString("channel"),
                            "empty" to json.optBoolean("empty"),
                            "amount" to if (json.isNull("amount")) null else json.optDouble("amount"),
                            "direction" to json.optString("direction"),
                            "cardTail" to json.optString("cardTail"),
                            "channelHint" to json.optString("channelHint"),
                            "folded" to json.optInt("folded"),
                            "cleaned" to json.optString("cleaned"),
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

    /** 删除指定 id 的记录（入账成功后调用），其余保留。 */
    fun removeRecords(context: Context, ids: List<String>) {
        if (ids.isEmpty()) return
        try {
            val file = file(context)
            if (!file.exists()) return
            val drop = ids.toSet()
            val kept = file.readLines().filter { line ->
                if (line.isBlank()) return@filter false
                val id = try {
                    JSONObject(line).optString("id")
                } catch (_: Exception) {
                    ""
                }
                id.isNotEmpty() && !drop.contains(id)
            }
            file.writeText(kept.joinToString("\n") + if (kept.isEmpty()) "" else "\n")
        } catch (_: Exception) {
        }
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

    private fun appLabel(context: Context, pkg: String): String = try {
        val pm = context.packageManager
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        ""
    }

    private fun file(context: Context) = File(context.filesDir, FILE_NAME)

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
