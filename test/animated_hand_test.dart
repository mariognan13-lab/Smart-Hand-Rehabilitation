import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_glove_app/models/sensor_data.dart';
import 'package:smart_glove_app/theme/app_theme.dart';
import 'package:smart_glove_app/widgets/animated_hand.dart';

Widget fixture(
  String? packet, {
  int? inspected,
  bool light = false,
  Key? handKey,
  ValueChanged<int?>? onFingerSelected,
}) => MaterialApp(
  theme: light ? AppTheme.lightTheme : AppTheme.darkTheme,
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 270,
        height: 350,
        child: AnimatedHand(
          key: handKey,
          data: packet == null ? null : SensorData.fromCsv(packet),
          selectedFinger: inspected,
          onFingerSelected: onFingerSelected ?? (_) {},
        ),
      ),
    ),
  ),
);

final canvas = find.byKey(const ValueKey('hand-canvas'));

Future<void> showHand(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.runAsync(AnimatedHand.preload);
  await tester.pumpAndSettle();
}

Future<Uint8List> pixels(WidgetTester tester) async {
  final image = await captureImage(tester.element(canvas));
  final rgba = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  return rgba;
}

Future<Uint8List> frame(WidgetTester tester) async =>
    (await tester.runAsync(() => pixels(tester)))!;

Uint8List region(Uint8List rgba, Rect area) => Uint8List.fromList([
  for (var y = area.top.toInt(); y < area.bottom.toInt(); y++)
    for (var x = area.left.toInt(); x < area.right.toInt(); x++)
      for (var channel = 0; channel < 4; channel++)
        rgba[(y * 270 + x) * 4 + channel],
]);

void main() {
  testWidgets('inspection adds markers without moving the hand', (
    tester,
  ) async {
    await showHand(tester, fixture('0,0,0,0,0,600'));
    final before = await frame(tester);
    await tester.pumpWidget(fixture('0,0,0,0,0,600', inspected: 2));
    await tester.pumpAndSettle();
    final after = await frame(tester);

    var changedPixels = 0;
    for (var i = 0; i < before.length; i += 4) {
      if (before[i] != after[i] || before[i + 3] != after[i + 3]) {
        changedPixels++;
      }
    }
    expect(changedPixels, inInclusiveRange(1, 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(await frame(tester), equals(after));
  });

  for (final light in [false, true]) {
    testWidgets(
      'each sensor curls its own digit in ${light ? 'light' : 'dark'} mode',
      (tester) async {
        final tips =
            [
                  Rect.fromLTRB(36, 155, 61, 181),
                  Rect.fromLTRB(103, 34, 132, 57),
                  Rect.fromLTRB(142, 20, 170, 45),
                  Rect.fromLTRB(185, 40, 211, 63),
                  Rect.fromLTRB(207, 85, 237, 110),
                ]
                .map(
                  (area) => Rect.fromLTRB(
                    270 - area.right,
                    area.top,
                    270 - area.left,
                    area.bottom,
                  ),
                )
                .toList();
        await showHand(tester, fixture('0,0,0,0,0,600', light: light));
        final open = await frame(tester);
        for (var bent = 0; bent < tips.length; bent++) {
          final packet = [
            for (var i = 0; i < 5; i++)
              if (i == bent) 70 else 0,
            600,
          ];
          await tester.pumpWidget(fixture(packet.join(','), light: light));
          await tester.pumpAndSettle();
          final curled = await frame(tester);
          for (var finger = 0; finger < tips.length; finger++) {
            final openTip = region(open, tips[finger]);
            expect(
              region(curled, tips[finger]),
              finger == bent ? isNot(equals(openTip)) : equals(openTip),
              reason: 'sensor $bent, tip $finger',
            );
          }
        }
      },
    );
  }

  testWidgets('stationary packets and grip changes produce no hand animation', (
    tester,
  ) async {
    await showHand(tester, fixture('0,0,0,0,0,400'));
    final still = await frame(tester);
    for (final packet in ['0,0,0,0,0,400', '0,0,0,0,0,800']) {
      await tester.pumpWidget(fixture(packet));
      await tester.pump(const Duration(milliseconds: 60));
      expect(await frame(tester), equals(still));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(await frame(tester), equals(still));
  });

  testWidgets('a new index reading cannot restart an animating thumb', (
    tester,
  ) async {
    await showHand(tester, fixture('0,0,0,0,0,600'));
    final open = await frame(tester);
    await tester.pumpWidget(fixture('90,0,0,0,0,600'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpWidget(fixture('90,60,0,0,0,600'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final moving = await frame(tester);
    await tester.pumpWidget(
      fixture('90,0,0,0,0,600', handKey: const ValueKey('reference')),
    );
    await tester.pumpAndSettle();
    final settled = await frame(tester);
    const thumbArea = Rect.fromLTWH(185, 145, 75, 107);
    expect(region(settled, thumbArea), isNot(equals(region(open, thumbArea))));
    expect(region(moving, thumbArea), equals(region(settled, thumbArea)));
  });

  testWidgets('a tap selects a finger while dragging leaves the view fixed', (
    tester,
  ) async {
    final selections = <int?>[];
    await showHand(
      tester,
      fixture('0,0,0,0,0,600', onFingerSelected: selections.add),
    );
    final front = await frame(tester);
    expect(region(front, const Rect.fromLTWH(0, 0, 20, 150)), everyElement(0));
    expect(find.byType(IconButton), findsNothing);
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(157, 73));
    expect(selections, [1]);

    await tester.dragFrom(tester.getCenter(canvas), const Offset(65, 0));
    await tester.pumpAndSettle();
    expect(await frame(tester), equals(front));
    expect(selections, [1]);
  });

  testWidgets('signal loss immediately restores the still reference pose', (
    tester,
  ) async {
    await showHand(tester, fixture('0,0,0,0,0,600'));
    await tester.pumpWidget(fixture('60,0,45,0,0,600'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpWidget(fixture(null, inspected: 2));
    await tester.pump();
    final missing = await frame(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(await frame(tester), equals(missing));
    await tester.pumpWidget(
      fixture(null, inspected: 2, handKey: const ValueKey('reference')),
    );
    await tester.pumpAndSettle();
    expect(await frame(tester), equals(missing));
  });
}
