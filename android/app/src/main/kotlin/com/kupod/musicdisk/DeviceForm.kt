package com.kupod.musicdisk

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration

/** 同一個安裝包供手機、平板與電視使用，由這裡在執行時判斷裝置形態。 */
object DeviceForm {
    /** Dart 側對應 `SettingsRepository.getRemoteControlMode`。 */
    private const val PREF_REMOTE_MODE = "flutter.settings_remote_control_mode"

    private const val FEATURE_PC = "android.hardware.type.pc"

    @Volatile
    private var cached: Boolean? = null

    /** 是否以電視方式操作。整個行程只判斷一次，設定變更於下次啟動生效。 */
    fun isTv(context: Context): Boolean =
        cached ?: (isForcedByUser(context) || isTvHardware(context)).also { cached = it }

    private fun isForcedByUser(context: Context): Boolean = runCatching {
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString(PREF_REMOTE_MODE, null) == "always_on"
    }.getOrDefault(false)

    private fun isTvHardware(context: Context): Boolean = runCatching {
        val uiMode = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) return@runCatching true
        val pm = context.packageManager
        if (pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) return@runCatching true
        // 未經認證的盒子常不回報電視形態，但也沒有觸控螢幕；排除同樣可能沒有觸控的車機與電腦。
        !pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN) &&
            !pm.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE) &&
            !pm.hasSystemFeature(FEATURE_PC)
    }.getOrDefault(false)
}
