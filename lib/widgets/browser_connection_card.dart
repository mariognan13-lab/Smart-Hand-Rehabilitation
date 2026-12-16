import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../providers/glove_data_provider.dart';
import '../services/browser_glove.dart';
import '../screens/patient_assignment_screen.dart';
import 'animated_hand.dart';
import 'app_components.dart';

class BrowserConnectionCard extends StatelessWidget {
  const BrowserConnectionCard({super.key, this.showHand = false});

  final bool showHand;

  @override
  Widget build(BuildContext context) {
    final (connecting, error, patient) = context.select(
      (GloveDataProvider p) =>
          (p.isConnecting, p.connectionError, p.preparedPatient),
    );
    final strings = context.strings;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final available = browserSerialAvailable;
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(strings.connectGlove, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          available ? strings.webPairGloveHint : strings.webSerialUnavailable,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        if (available) ...[
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: connecting
                ? null
                : patient == null
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const PatientAssignmentScreen(beforeConnection: true),
                    ),
                  )
                : () => context.read<GloveDataProvider>().connectToDevice(
                    BtcDevice(
                      address: 'web-serial',
                      name: strings.connectedDevice,
                    ),
                  ),
            icon: connecting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bluetooth_rounded),
            label: Text(
              connecting
                  ? strings.webConnecting
                  : patient == null
                  ? strings.assignPatient
                  : strings.webSelectGlove,
            ),
          ),
          if (patient != null) ...[
            const SizedBox(height: 10),
            Text(
              '${patient.name} · ${patient.mailAddress}',
              style: theme.textTheme.bodySmall,
            ),
            TextButton(
              onPressed: connecting
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const PatientAssignmentScreen(
                          beforeConnection: true,
                        ),
                      ),
                    ),
              child: Text(strings.editPatientDetails),
            ),
          ],
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              strings.webConnectionFailed,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );

    return ClinicalCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showPreview = showHand && constraints.maxWidth >= 620;
          return Row(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.all(showPreview ? 32 : 20),
                  child: controls,
                ),
              ),
              if (showPreview)
                SizedBox(
                  width: 262,
                  height: 246,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      border: Border(
                        left: BorderSide(color: colors.outlineVariant),
                      ),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(16),
                      ),
                    ),
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: AnimatedHand(
                            data: null,
                            selectedFinger: null,
                            onFingerSelected: (_) {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
