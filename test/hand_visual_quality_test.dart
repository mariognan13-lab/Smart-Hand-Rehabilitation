import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_glove_app/models/sensor_data.dart';
import 'package:smart_glove_app/theme/app_theme.dart';
import 'package:smart_glove_app/widgets/animated_hand.dart';

void main() {
  testWidgets('left hand renders at 4K and keeps all five touch targets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(3840, 2160);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final selections = <int?>[];
    for (final curled in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: RepaintBoundary(
            key: const ValueKey('preview'),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 1500,
                  height: 2000,
                  child: AnimatedHand(
                    data: SensorData.fromCsv(
                      curled ? '70,65,60,55,50,600' : '0,0,0,0,0,600',
                    ),
                    selectedFinger: null,
                    onFingerSelected: selections.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(AnimatedHand.preload);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hand-canvas')), findsOneWidget);
      expect(tester.takeException(), isNull);
      final image = await tester.runAsync(
        () =>
            captureImage(tester.element(find.byKey(const ValueKey('preview')))),
      );
      expect(image!.width, 3840);
      expect(image.height, 2160);
      const savePreview = bool.fromEnvironment('SAVE_HAND_PREVIEW');
      if (savePreview) {
        await tester.runAsync(() async {
          await Directory('build/previews').create(recursive: true);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/previews/left-hand-${curled ? 'curled' : 'open'}-4k.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      image.dispose();
    }
    // In the dorsal view a left thumb is on the right side of the screen.
    tester.view.physicalSize = const Size(270, 350);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedHand(
            data: SensorData.fromCsv('0,0,0,0,0,600'),
            selectedFinger: null,
            onFingerSelected: selections.add,
          ),
        ),
      ),
    );
    await tester.runAsync(AnimatedHand.preload);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hand-canvas')), findsOneWidget);
    for (final point in [
      const Offset(221, 165),
      const Offset(157, 73),
      const Offset(114, 55),
      const Offset(72, 70),
      const Offset(48, 115),
    ]) {
      await tester.tapAt(point);
    }
    expect(selections, [0, 1, 2, 3, 4]);
  });
}
