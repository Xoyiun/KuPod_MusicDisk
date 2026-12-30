import '../../../data/repositories/settings_repository.dart';

/// 备份与还原时可以单独勾选的一组设置，对应设置页的一个分类或子页。
///
/// [name] 会写进备份文件，改名会让旧备份认不出这一组；[category] 与
/// [subpage] 只用来在设置页的层级里定位，跟着设置页标题改即可。
///
/// [keys] 以 `*` 结尾的是前缀，完整键名优先，其次取最长的前缀。
enum SettingsBackupGroup {
  theme('外观', '主题与质感', {
    'theme_mode',
    'settings_theme_mode',
    'settings_follow_carwith_dark',
    'use_dynamic_color',
    'use_cover_dynamic_color',
    'manual_seed_color',
    'color_scheme_variant',
    'use_oled_black',
    'settings_liquid_glass_enabled',
    'settings_liquid_glass_quality',
    'settings_bottom_chrome_blur',
  }),
  liquidGlass('外观', '液态玻璃', {'settings_liquid_glass_style_overrides'}),
  fontDisplay('外观', '字体与显示', {
    'custom_text_color',
    'emphasized_typography',
    'ui_display_scale',
    'ui_scale',
    'settings_ui_scale',
  }),
  shellLayout('外观', '导航与窗口布局', {
    'nav_label_behavior',
    'rail_width_adjustment',
    'grid_columns',
    'desktop_sidebar_width',
    'desktop_detail_ratio',
    'settings_hide_navbar_on_secondary',
    'settings_navbar_scroll_collapse',
    'settings_miniplayer_scroll_sink',
    'settings_secondary_player_*',
    'settings_desktop_mode_enabled',
    'settings_windows_two_pane_enabled',
    'settings_windows_close_to_tray',
  }),
  carMode('外观', '车机模式', {'settings_car_mode_*'}),
  background('外观', '界面背景', {
    'background_blur',
    'background_opacity',
    'use_text_shadow',
    'text_shadow_blur',
  }),
  playerStyle('播放页样式', '', {
    'use_am_style_player',
    'lyric_align_position',
    'lyric_animation_presets_v1',
    'lyric_blur_*',
    'lyric_cascade_*',
    'lyric_dynamic_color_mix_ratio',
    'lyric_early_line_switch',
    'lyric_entry_blur_fade_ms',
    'lyric_fill_mode',
    'lyric_glow_fixed_threshold_ms',
    'lyric_glow_intensity',
    'lyric_glow_threshold_*',
    'lyric_gradient_fill_ratio',
    'lyric_inactive_scale',
    'lyric_interlude_*',
    'lyric_lift_height_px',
    'lyric_line_distance_opacity_*',
    'lyric_played_opacity',
    'lyric_unplayed_opacity',
    'lyric_aux_played_opacity',
    'lyric_aux_unplayed_opacity',
    'lyric_prestart_bias_ms',
    'lyric_stagger_from_current',
  }),
  playerChrome('播放页样式', '顶栏与横屏布局', {
    'settings_landscape_detached_controls',
    'settings_symmetric_wide_pane',
    'settings_wide_pane_*',
    'settings_top_bar_*',
    'settings_am_landscape_edge_fade',
  }),
  cover('播放页样式', '封面与动态', {
    'settings_reduce_artwork_quality_400',
    'settings_dynamic_album_cover',
    'settings_dynamic_album_cover_on_mobile',
    'settings_cover_shadow_strength',
    'settings_depth_cover_*',
  }),
  // 播放页歌词的字号、字重等排版也归在这里。
  lyricEffect('播放页样式', '歌词显示与交互', {
    'lyric_*',
    'md3_lyric_*',
    'settings_show_lyrics',
  }),
  spectrum('播放页样式', '音乐频谱', {'settings_spectrum_*'}),
  progressBar('播放页样式', '进度条', {
    'settings_seek_bar_wave_enabled',
    'settings_seek_bar_eco_mode',
  }),
  playerBackground('播放页样式', '播放页背景', {
    'use_artist_photo_background',
    'artist_photo_interval',
    'artist_photo_opacity',
    'am_player_blur',
    'lyric_use_flowing_background',
    'lyric_flowing_background_style',
    'lyric_pear_mesh_blur_scale',
  }),
  lyricPush('歌词', '歌词推送', {
    'lyric_push_*',
    'lyricon_*',
    'super_lyric_*',
    'settings_lyric_info_*',
  }),
  deviceLyric('歌词', '设备歌词', {
    'settings_dl_*',
    'settings_bluetooth_lyric_*',
    'settings_lock_screen_lyric_enabled',
    'settings_carwith_lyric_enabled',
    'settings_flyme_*',
  }),
  lyricContent('歌词', '歌词显示与同步', {
    'lyric_show_ruby',
    'lyric_show_translation',
    'lyric_hide_credits',
    'lyric_credit_pattern',
    'lyric_time_offset_ms',
    'md3_lyric_show_auxiliary',
  }),
  haptics('震动反馈', '', {'settings_haptics_*', 'settings_music_haptics_*'}),
  audioQuality('播放', '音质、VIP 与输出', {
    'settings_default_quality',
    'settings_default_quality_wifi',
    'settings_default_quality_mobile',
    'settings_auto_receive_vip',
    'settings_show_quality_downgrade_toast',
    'enable_32bit_output',
  }),
  audioOffload('播放', '硬件解码播放', {'settings_audio_offload_enabled'}),
  audioEffects('播放', '音效与音量', {
    'eq_*',
    'viper_eq_gain_*',
    'settings_viper_*',
    'settings_volume_normalization_*',
    'settings_disable_system_audio_effects',
  }),
  playbackBehavior('播放', '播放行为', {
    'player_volume',
    'settings_restore_memory',
    'settings_auto_play',
    'settings_startup_auto_play',
    'settings_startup_auto_play_source',
    'settings_startup_auto_play_open_page',
    'settings_skip_live_enabled',
    'settings_mv_audio_fallback',
    'settings_ignore_audio_focus',
    'settings_audio_focus_interruption_mode',
  }),
  transition('播放', '播放过渡', {
    'settings_pause_fade_enabled',
    'settings_gapless_enabled',
    'settings_crossfade_*',
    'settings_automix_enabled',
  }),
  accompany('播放', '伴唱', {'settings_accompany_*'}),
  listeningData('播放', '听歌数据', {
    'settings_upload_listening_duration',
    'settings_play_history_*',
    'settings_listen_stats_recording_enabled',
  }),
  backgroundPlayback('播放', '后台播放可靠性', {
    'settings_continuous_progress_sync',
    'settings_swipe_exit_on_task_removed',
    'settings_keepalive_notification_enabled',
    'settings_idle_keepalive_stop_minutes',
    'settings_sleep_timer_kill_background',
  }),
  screenVideo('播放', '屏幕、视频与弹幕', {
    'settings_zen_cover_long_press',
    'settings_landscape_immersive',
    'settings_keep_screen_on',
    'settings_auto_pip',
    'settings_mv_danmaku_*',
    'settings_song_danmaku_*',
  }),
  listInteraction('播放', '列表、评论与匹配', {
    'settings_playlist_alphabet_index_bar_enabled',
    'settings_close_local_music_comments',
    'comment_display_font_size',
    'settings_auto_match_online',
    'settings_cloud_upload_match',
    'settings_mini_player_swipe_switch',
    'settings_cover_swipe_switch',
    'settings_sort_collected_by_latest_click',
    'settings_created_playlist_sort',
    'settings_collected_playlist_sort',
  }),
  usbExclusive('播放', 'USB 独占', {'usb_*', 'settings_direct_pcm_*'}),
  remoteControl('遥控器', '', {'settings_remote_control_mode'}),
  desktopShortcut('桌面快捷方式', '', {
    'settings_desktop_shortcut_order',
    'settings_hidden_desktop_shortcuts',
  }),
  home('主页管理', '', {
    'settings_tab_order',
    'settings_hidden_tabs',
    'settings_tab_config_migration_version',
    'settings_coverflow_source',
    'settings_discover_sections',
  }),
  aiAgent('AI 代理', '', {'settings_mcp_*'}),
  localData('本地服务与数据', '', {
    'settings_cache_size',
    'local_music_filter_short_audio',
  }),
  about('关于', '', {
    'settings_update_reminder_enabled',
    'settings_legacy_app_icon_enabled',
  });

  const SettingsBackupGroup(this.category, this.subpage, this.keys);

  final String category;

  /// 所属子页；空串表示分类页自己的内容。
  final String subpage;
  final Set<String> keys;

  /// 属于设置、但不应离开本机的键，以及还原设置时它们跟随的组。
  static const Map<String, SettingsBackupGroup> localOnlyKeys = {
    // 旧版明文 MCP 令牌（迁移到安全存储前可能仍在）。
    'settings_mcp_token': aiAgent,
    'settings_mcp_token_secure': aiAgent,
    // 歌单 ID 属于账号数据，歌词匹配记录会透露听过的歌。
    'settings_created_playlist_order': listInteraction,
    'settings_collected_playlist_order': listInteraction,
    'lyric_manual_selection_map': lyricContent,
    // 依赖本机文件：换设备后路径无效，路径里也可能有系统用户名。
    'font_source': fontDisplay,
    'custom_font_path': fontDisplay,
    'lyric_font_source': lyricEffect,
    'lyric_custom_font_path': lyricEffect,
    'md3_lyric_font_source': lyricEffect,
    'md3_lyric_custom_font_path': lyricEffect,
    'use_background_image': background,
    'background_image_path': background,
    'use_background_monet': background,
    'local_music_scan_folders': localData,
    'local_music_excluded_folders': localData,
    'local_music_scan_only_selected_folders': localData,
    // 手机／平板形态由设备决定。
    'device_type': shellLayout,
  };

  /// 备份时 [key] 所属的组；不是设置、只留在本机或尚未归类时返回 null。
  static SettingsBackupGroup? of(String key) =>
      localOnlyKeys.containsKey(key) ? null : ownerOf(key);

  /// 还原设置时 [key] 所属的组，包含只留在本机的键。
  static SettingsBackupGroup? ownerOf(String key) {
    if (!SettingsRepository.isUserSettingKey(key)) return null;
    final localOwner = localOnlyKeys[key];
    if (localOwner != null) return localOwner;
    SettingsBackupGroup? best;
    var bestLength = -1;
    for (final group in values) {
      for (final pattern in group.keys) {
        if (pattern == key) return group;
        if (!pattern.endsWith('*')) continue;
        final prefix = pattern.substring(0, pattern.length - 1);
        if (prefix.length > bestLength && key.startsWith(prefix)) {
          best = group;
          bestLength = prefix.length;
        }
      }
    }
    return best;
  }
}
