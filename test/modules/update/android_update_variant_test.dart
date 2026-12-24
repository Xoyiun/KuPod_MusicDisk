import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/update/android_update_service.dart';

void main() {
  test('除錯版包名沿用同變體的標籤', () {
    final service = AndroidUpdateService();
    for (final pkg in ['com.kupod.musicdisk', 'com.kupod.musicdisk.tv']) {
      expect(
        service.variantLabelForPackage('$pkg.debug'),
        service.variantLabelForPackage(pkg),
      );
    }
    expect(
      service.variantLabelForPackage('com.kupod.musicdisk.tv.debug'),
      contains('TV'),
    );
  });
}
