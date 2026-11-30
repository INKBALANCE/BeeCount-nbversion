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
