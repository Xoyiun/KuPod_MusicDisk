// 電視沿用平板外殼時的遙控器焦點鏈：側欄 ↔ 內容 ↔ 懸浮播放器。
import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/build_flags.dart';
import 'package:kupod_musicdisk/core/glass/glass_mode.dart';
import 'package:kupod_musicdisk/core/layout/responsive_layout.dart';
import 'package:kupod_musicdisk/core/layout/responsive_shell.dart';
import 'package:kupod_musicdisk/core/services/desktop_lyric_service.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/player/secondary_mini_player.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/device_provider.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:kupod_musicdisk/providers/tab_config_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlayer extends PlayerProvider {
  @override
  Song? get currentSong => Song(
    id: 's0',
    title: '标题',
    artist: 'artist',
    album: 'album',
    duration: const Duration(seconds: 60),
  );

  @override
  bool get isPlaying => false;

  int previousCalls = 0;

  @override
  Future<void> previous({bool autoPlay = true}) async => previousCalls++;
}

void main() {
  Zone.root.run<void>(() => DesktopLyricService.instance);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugIsTvDevice = true;
  });
  tearDown(() {
    debugIsTvDevice = false;
    kLiquidGlassEnabled.value = false;
  });

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> pumpShell(WidgetTester tester) async {
    // 1080p 電視的邏輯尺寸：短邊只有 540dp，仍須採平板版面。
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerProvider>(create: (_) => _FakePlayer()),
          ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ChangeNotifierProvider(create: (_) => DeviceProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => TabConfigProvider()),
        ],
        child: MaterialApp(
          builder: Dpad.wrap(theme: const DpadThemeData(scrollPadding: 88)),
          home: const _Shell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('電視採用平板側欄', (tester) async {
    await pumpShell(tester);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(isPadLayout(tester.element(find.byType(_Shell))), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('側欄選分頁後焦點留在側欄，右鍵進內容，左鍵回側欄', (tester) async {
    await pumpShell(tester);
    expect(focused(), startsWith('tv/nav'));

    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('b-0'), findsOneWidget);
    expect(focused(), startsWith('tv/nav'));

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), startsWith('b-'));

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), startsWith('tv/nav'));
    expect(focused(), endsWith('-1'));
  });

  testWidgets('內容到底後下鍵到懸浮播放器，上鍵回內容', (tester) async {
    await pumpShell(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), startsWith('a-'));
    for (var i = 0; i < 12 && focused() != 'player-bar'; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 'player-bar');

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), startsWith('a-'));
  });

  testWidgets('播放器右側按鈕可用右鍵到達，上一首按 OK 生效', (tester) async {
    await pumpShell(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 12 && focused() != 'player-bar'; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    final previous = find.byTooltip('上一首');
    expect(previous, findsOneWidget);
    bool onPrevious() =>
        tester.getRect(previous).inflate(1).contains(
          FocusManager.instance.primaryFocus!.rect.center,
        );
    for (var i = 0; i < 4 && !onPrevious(); i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(onPrevious(), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    final player =
        tester.element(find.byType(_Shell)).read<PlayerProvider>()
            as _FakePlayer;
    expect(player.previousCalls, 1);
  });

  group('液態玻璃', () {
    setUp(() => kLiquidGlassEnabled.value = true);

    testWidgets('電視改用底部 Dock，左右移動、OK 切分頁、上鍵回內容', (tester) async {
      await pumpShell(tester);
      expect(find.byType(prism.NavigationDock), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(focused(), 'tv/nav-0');

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(), 'tv/nav-1');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('b-0'), findsOneWidget);
      expect(focused(), 'tv/nav-1');

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), startsWith('b-'));
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'tv/nav-1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('內容 → 播放器 → Dock 可連續到達並返回', (tester) async {
      await pumpShell(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), startsWith('a-'));
      for (var i = 0; i < 12 && focused() != 'player-bar'; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), 'player-bar');
      for (var i = 0; i < 6 && focused() != 'tv/nav-0'; i++) {
        await press(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(focused(), 'tv/nav-0');
      for (var i = 0; i < 6 && focused() != 'player-bar'; i++) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      }
      expect(focused(), 'player-bar');
    });
  });
}

class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  static const _tabs = [
    TabItem(id: 'a', label: 'A'),
    TabItem(id: 'b', label: 'B'),
  ];
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return ResponsiveScaffold(
      destinations: [
        for (final t in _tabs)
          NavigationDestination(icon: const Icon(Icons.home), label: t.label),
      ],
      railDestinations: [
        for (final t in _tabs)
          NavigationRailDestination(
            icon: const Icon(Icons.home),
            label: Text(t.label),
          ),
      ],
      drawerDestinations: const [],
      selectedIndex: _index,
      glassWideRowCapsulePresent: true,
      onDestinationSelected: (i) => setState(() => _index = i),
      body: ResponsiveShell(
        visibleTabs: _tabs,
        selectedIndex: _index,
        pageBuilder: (id, _) => SecondaryMiniPlayerHost(
          tabId: id,
          child: ListView(
            children: [
              for (var i = 0; i < 6; i++)
                DpadFocusable(
                  debugLabel: '$id-$i',
                  onSelect: () {},
                  child: SizedBox(height: 56, child: Text('$id-$i')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
