import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/listen_stats_record_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 關閉聽歌統計記錄，供會播放歌曲、但不驗證統計的元件測試在 `main` 開頭呼叫。
///
/// 銷毀 `PlayerProvider` 會把當前這段收聽寫進真實的 sqlite。寫入期間 sqflite 掛著
/// 10 秒的鎖警告計時器，要等真實 I/O 完成才取消；`testWidgets` 收尾時若還沒寫完，
/// 就會報「A Timer is still pending」，機器慢時才偶爾發生。
void disableListenStatsRecording() {
  setUpAll(() async {
    // 開關每個行程只從偏好載入一次，先載入完再關，之後不會被載入值蓋回開啟。
    SharedPreferences.setMockInitialValues({});
    await ListenStatsRecordService.instance.syncRecordingEnabledFromPrefs();
    ListenStatsRecordService.recordingEnabled.value = false;
  });
  tearDownAll(() => ListenStatsRecordService.recordingEnabled.value = true);
}
