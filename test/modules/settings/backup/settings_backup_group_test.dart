import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/repositories/settings_repository.dart';
import 'package:kupod_musicdisk/modules/settings/backup/settings_backup_group.dart';
import 'package:kupod_musicdisk/modules/settings/settings_search_index.g.dart';

/// 看起来像设置键、其实不是偏好键的字符串。
const _notPreferences = {
  'usb_device_available',
  'usb_exclusive_debug_text',
  'usb_exclusive_debug_tile',
  // 只是导航历史或前缀本身。
  'lyric_info',
};

void main() {
  test('每一组都对应设置页现有的分类与子页', () {
    final places = {
      for (final entry in kSettingsSearchIndex) (entry.category, entry.subpage),
    };
    for (final group in SettingsBackupGroup.values) {
      expect(
        places,
        contains((group.category, group.subpage)),
        reason: group.name,
      );
    }
  });

  test('代码里的设置键都已归类，或明确只留在本机', () {
    final literal = RegExp(
      r"'((?:settings|lyric|md3_lyric|lyricon|super_lyric|eq|viper_eq|usb)_[a-z0-9_]*[a-z0-9])'",
    );
    final missing = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.contains('backup')) continue;
      for (final match in literal.allMatches(file.readAsStringSync())) {
        final key = match.group(1)!;
        if (!SettingsRepository.isUserSettingKey(key) ||
            _notPreferences.contains(key) ||
            SettingsBackupGroup.localOnlyKeys.containsKey(key)) {
          continue;
        }
        if (SettingsBackupGroup.of(key) == null) missing.add(key);
      }
    }
    expect(missing, isEmpty);
  });

  test('列出的键都在设置范围内，且不与只留在本机的键重复', () {
    for (final group in SettingsBackupGroup.values) {
      for (final pattern in group.keys) {
        final key = pattern.replaceAll('*', 'x');
        expect(SettingsRepository.isUserSettingKey(key), isTrue, reason: key);
        expect(SettingsBackupGroup.localOnlyKeys.containsKey(key), isFalse);
        expect(SettingsBackupGroup.of(key), group, reason: key);
      }
    }
  });

  test('完整键名优先于前缀，账号与令牌不归入任何组', () {
    expect(
      SettingsBackupGroup.of('lyric_font_size'),
      SettingsBackupGroup.lyricEffect,
    );
    expect(
      SettingsBackupGroup.of('lyric_push_roma'),
      SettingsBackupGroup.lyricPush,
    );
    expect(
      SettingsBackupGroup.of('lyric_use_flowing_background'),
      SettingsBackupGroup.playerBackground,
    );
    for (final key in [
      'kugou_token',
      'settings_mcp_token',
      'settings_signed_days_123',
      'background_image_path',
    ]) {
      expect(SettingsBackupGroup.of(key), isNull, reason: key);
    }
  });
}
