import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../models/sensor_data.dart';
import '../providers/glove_data_provider.dart';
import '../widgets/animated_hand.dart';
import '../widgets/app_components.dart';

class LiveHandScreen extends StatefulWidget {
  const LiveHandScreen({super.key});

  @override
  State<LiveHandScreen> createState() => _LiveHandScreenState();
}

class _LiveHandScreenState extends State<LiveHandScreen> {
  int? _selectedFinger;

  void _selectFinger(int? finger) {
    if (_selectedFinger != finger) setState(() => _selectedFinger = finger);
  }

  @override
  Widget build(BuildContext context) {
    final data = context.select(
      (GloveDataProvider provider) => provider.currentData,
    );
    final strings = context.strings;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final movement = ClinicalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: strings.movement, caption: strings.leftHand),
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 1.13,
            child: AnimatedHand(
              data: data,
              selectedFinger: _selectedFinger,
              onFingerSelected: _selectFinger,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            strings.tapFinger,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    final readings = _LiveReadings(
      data: data,
      selectedFinger: _selectedFinger,
      onFingerSelected: _selectFinger,
    );

    return Scaffold(
      body: ResponsivePage(
        maxWidth: 1000,
        child: ListView(
          children: [
            AppPageHeader(
              title: strings.liveHand,
              trailing: StatusPill(
                label: data == null ? strings.noSignal : strings.live,
                icon: data == null
                    ? Icons.sensors_off_rounded
                    : Icons.sensors_rounded,
              ),
            ),
            const SizedBox(height: 20),
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 700) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: movement),
                      const SizedBox(width: 20),
                      Expanded(flex: 4, child: readings),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [movement, const SizedBox(height: 16), readings],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveReadings extends StatelessWidget {
  const _LiveReadings({
    required this.data,
    required this.selectedFinger,
    required this.onFingerSelected,
  });

  final SensorData? data;
  final int? selectedFinger;
  final ValueChanged<int?> onFingerSelected;

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = Theme.of(context).colorScheme;
    final readings = [
      data?.thumb,
      data?.index,
      data?.middle,
      data?.ring,
      data?.pinky,
    ];
    final finger = selectedFinger;
    final bend = data == null
        ? null
        : finger != null
        ? readings[finger]
        : readings.fold<int>(0, (sum, reading) => sum + reading!) ~/
              readings.length;

    return ClinicalCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: strings.fingerReadings,
            caption: strings.liveBendScale,
            action: Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: ChoiceChip(
                label: Text(strings.all),
                selected: selectedFinger == null,
                showCheckmark: false,
                selectedColor: colors.primary,
                labelStyle: TextStyle(
                  color: selectedFinger == null
                      ? colors.onPrimary
                      : colors.onSurface,
                ),
                onSelected: (_) => onFingerSelected(null),
              ),
            ),
          ),
          const SizedBox(height: 10),
          for (var finger = 0; finger < readings.length; finger++)
            _FingerBar(
              finger: finger,
              value: readings[finger],
              selected: selectedFinger == finger,
              onTap: () => onFingerSelected(finger),
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ReadingLabel(
                  label: finger == null
                      ? strings.averageBend
                      : strings.fingerBend(strings.fingerName(finger)),
                  value: bend == null ? '--' : '$bend/90',
                  valueKey: const ValueKey('selected-bend'),
                ),
                if (finger == null) ...[
                  const SizedBox(height: 6),
                  _ReadingBar(
                    key: const ValueKey('live-average-bar'),
                    value: bend,
                    maximum: 90,
                    color: colors.primary,
                  ),
                ],
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          Tooltip(
            message: strings.gripHint,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ReadingLabel(
                    label: strings.grip,
                    value: data == null ? '--' : '${data!.grip}/1023',
                    valueKey: const ValueKey('live-grip-value'),
                  ),
                  const SizedBox(height: 7),
                  _ReadingBar(
                    key: const ValueKey('live-grip-bar'),
                    value: data?.grip,
                    maximum: 1023,
                    color: colors.primary,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FingerBar extends StatelessWidget {
  const _FingerBar({
    required this.finger,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final int finger;
  final int? value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = context.strings.fingerName(finger);
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(8);
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      value: value == null ? context.strings.noSignal : '$value/90',
      child: Material(
        color: selected ? colors.surfaceContainerHigh : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          key: ValueKey('live-finger-$finger'),
          borderRadius: radius,
          onTap: onTap,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ReadingLabel(
                    label: name,
                    value: value?.toString() ?? '--',
                    valueKey: ValueKey('live-finger-value-$finger'),
                  ),
                  const SizedBox(height: 5),
                  _ReadingBar(
                    key: ValueKey('live-finger-bar-$finger'),
                    value: value,
                    maximum: 90,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadingLabel extends StatelessWidget {
  const _ReadingLabel({
    required this.label,
    required this.value,
    this.valueKey,
  });

  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(child: Text(label, style: theme.textTheme.labelLarge)),
        const SizedBox(width: 8),
        Text(
          value,
          key: valueKey,
          style: theme.textTheme.labelLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ReadingBar extends StatelessWidget {
  const _ReadingBar({
    super.key,
    required this.value,
    required this.maximum,
    required this.color,
  });

  final int? value;
  final int maximum;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(
      value: (value ?? 0) / maximum,
      minHeight: 8,
      borderRadius: BorderRadius.circular(4),
      color: color,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      trackGap: 0,
      stopIndicatorRadius: 0,
    ),
  );
}
