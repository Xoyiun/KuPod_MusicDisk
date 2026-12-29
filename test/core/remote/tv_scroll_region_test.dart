import 'package:dpad/dpad.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/remote/tv_scroll_region.dart';

void main() {
  testWidgets('非 TV 构建（isTvDevice=false）原样透传 child，不产生 DpadRegion', (
    tester,
  ) async {
    const marker = Key('marker');
    await tester.pumpWidget(
      const TvScrollRegion(
        memoryKey: 'tv/test-row',
        child: SizedBox(key: marker),
      ),
    );
    expect(find.byKey(marker), findsOneWidget);
    expect(find.byType(DpadRegion), findsNothing);
  });
}