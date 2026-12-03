package com.tntlikely.beecount

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * 通知监听服务（C-0 探针）。
 *
 * 由系统托管：授权后开机自动绑定、应用更新后自动重绑，不依赖 App 是否在运行，
 * 也不需要前台服务或常驻进程。所有过滤与落盘逻辑在 [NotificationProbe] 里。
 */
class NotificationProbeService : NotificationListenerService() {
    override fun onListenerConnected() {
        NotificationProbe.markConnected(true)
    }

    override fun onListenerDisconnected() {
        NotificationProbe.markConnected(false)
        // 断开后主动重试，多数情况下不必重启手机；进程被冻结时这几次也会落空，
        // 回到前台时 MainActivity 会再补一次
        scheduleRebind(0)
    }

    private fun scheduleRebind(attempt: Int) {
        // 系统解绑后不一定会立刻允许重绑，鸿蒙上尤其明显。重试窗口拉到约
        // 1.5 分钟，覆盖"进程刚被回收、系统还没准备好"的那段时间。
        val delays = longArrayOf(1000L, 5000L, 15000L, 60000L)
        if (attempt >= delays.size) {
            LoggerPlugin.warning("NotificationProbe", "断线重试 ${delays.size} 次仍未恢复，等待回前台再试")
            return
        }
        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
            if (NotificationProbe.isConnected()) return@postDelayed
            LoggerPlugin.info("NotificationProbe", "断线重试 #${attempt + 1}")
            NotificationProbe.rebind(this, "断线重试#${attempt + 1}")
            if (!NotificationProbe.isConnected()) scheduleRebind(attempt + 1)
        }, delays[attempt])
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val safe = sbn ?: return
        try {
            NotificationProbe.record(this, safe)
        } catch (_: Exception) {
            // 探针异常绝不能影响系统通知流程
        }
    }
}
