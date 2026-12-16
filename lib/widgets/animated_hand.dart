import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../models/sensor_data.dart';

part 'hand_model.dart';
part 'hand_renderer.dart';

/// Shows a modeled pose driven by the five independent glove sensors.
class AnimatedHand extends StatefulWidget {
  /// Prewarms the shared mesh and 4K material before the first live frame.
  static Future<void> preload() async {
    await _HandMesh.load();
  }

  const AnimatedHand({
    super.key,
    required this.data,
    required this.selectedFinger,
    required this.onFingerSelected,
  });

  final SensorData? data;
  final int? selectedFinger;
  final ValueChanged<int?> onFingerSelected;

  @override
  State<AnimatedHand> createState() => _AnimatedHandState();
}

class _AnimatedHandState extends State<AnimatedHand>
    with TickerProviderStateMixin {
  late final Future<_HandMesh> _mesh;
  late final List<AnimationController> _controllers;
  late final Listenable _frames;
  late List<double> _starts;
  late List<double> _targets;
  bool _reduceMotion = false;

  static List<double> _bends(SensorData? data) => [
    (data?.thumb ?? 0).toDouble(),
    (data?.index ?? 0).toDouble(),
    (data?.middle ?? 0).toDouble(),
    (data?.ring ?? 0).toDouble(),
    (data?.pinky ?? 0).toDouble(),
  ];

  @override
  void initState() {
    super.initState();
    _mesh = _HandMesh.load();
    _targets = _bends(widget.data);
    _starts = List.of(_targets);
    _controllers = [
      for (final _ in _targets)
        AnimationController(
          vsync: this,
          value: 1,
          duration: const Duration(milliseconds: 130),
        ),
    ];
    _frames = Listenable.merge(_controllers);
  }

  double _value(int finger) =>
      _starts[finger] +
      (_targets[finger] - _starts[finger]) *
          Curves.easeOutCubic.transform(_controllers[finger].value);

  void _snap(List<double> values) {
    _starts = List.of(values);
    _targets = List.of(values);
    for (final controller in _controllers) {
      controller.stop();
      controller.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _snap(_targets);
  }

  @override
  void didUpdateWidget(covariant AnimatedHand oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = _bends(widget.data);
    if (listEquals(incoming, _targets) &&
        (widget.data == null) == (oldWidget.data == null)) {
      return;
    }
    // Show the first sample and clear stale motion immediately.
    if (widget.data == null || oldWidget.data == null || _reduceMotion) {
      _snap(incoming);
      return;
    }
    for (var finger = 0; finger < incoming.length; finger++) {
      if (incoming[finger] == _targets[finger]) continue;
      _starts[finger] = _value(finger);
      _targets[finger] = incoming[finger];
      _controllers[finger].forward(from: 0);
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = Theme.of(context).colorScheme;
    final hasSignal = widget.data != null;
    final selected = widget.selectedFinger;
    return Semantics(
      image: true,
      label: !hasSignal
          ? strings.handNoSignal
          : selected == null
          ? strings.handLiveHint
          : strings.handInspected(strings.fingerName(selected)),
      child: FutureBuilder<_HandMesh>(
        future: _mesh,
        builder: (context, loaded) {
          final mesh = loaded.data;
          if (mesh == null) {
            return loaded.hasError
                ? Center(child: Text(strings.operationFailed))
                : const SizedBox.expand();
          }
          return LayoutBuilder(
            builder: (context, constraints) => AnimatedBuilder(
              animation: _frames,
              builder: (context, _) {
                final scene = _HandScene(
                  mesh: mesh,
                  size: constraints.biggest,
                  bends: [
                    for (var finger = 0; finger < _targets.length; finger++)
                      _value(finger),
                  ],
                );
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) => widget.onFingerSelected(
                    scene.fingerAt(details.localPosition),
                  ),
                  child: RepaintBoundary(
                    key: const ValueKey('hand-canvas'),
                    child: CustomPaint(
                      size: scene.size,
                      painter: _HandPainter(
                        scene: scene,
                        colors: colors,
                        hasSignal: hasSignal,
                        selectedFinger: selected,
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
