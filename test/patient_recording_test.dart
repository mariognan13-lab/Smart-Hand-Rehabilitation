import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_glove_app/l10n/generated/app_localizations.dart';
import 'package:smart_glove_app/models/patient_profile.dart';
import 'package:smart_glove_app/models/patient_recording.dart';
import 'package:smart_glove_app/models/rehab_session.dart';
import 'package:smart_glove_app/providers/glove_data_provider.dart';
import 'package:smart_glove_app/screens/app_shell.dart';
import 'package:smart_glove_app/screens/patient_history_view.dart';
import 'package:smart_glove_app/screens/patient_assignment_screen.dart';
import 'package:smart_glove_app/services/patient_recorder.dart';
import 'package:smart_glove_app/services/patient_store.dart';
import 'package:smart_glove_app/services/storage_service.dart';

import 'support/serial_link.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const device = BtcDevice(address: '00:11:22:33:44:55');
  late SerialLink link;
  late _PatientStore store;
  late PatientRecorder recorder;
  late GloveDataProvider provider;

  void receive(String frame) =>
      link.bytes.add(Uint8List.fromList(ascii.encode(frame)));

  PatientProfile profile(String id, {String city = 'Test city'}) =>
      PatientProfile(
        patientId: id,
        name: 'Test patient',
        phone: '01234567890',
        area: 'Test area',
        city: city,
        state: 'Test state',
        mailAddress: 'doctor@example.test',
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    link = SerialLink();
    store = _PatientStore();
    recorder = PatientRecorder(store);
    provider = GloveDataProvider(
      connector: (_) async => link,
      patientRecorder: recorder,
    );
    expect(await provider.connectToDevice(device), isTrue);
  });

  tearDown(() async {
    await provider.disconnect();
    provider.dispose();
  });

  testWidgets(
    'requires report email before preparing and connecting the glove',
    (tester) async {
      await tester.runAsync(provider.disconnect);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const PatientAssignmentScreen(beforeConnection: true),
                    ),
                  ),
                  child: const Text('Open intake'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open intake'));
      await tester.pumpAndSettle();
      Finder field(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );
      Future<void> fill(String label, String value) async {
        await tester.ensureVisible(field(label));
        await tester.enterText(field(label), value);
        await tester.pumpAndSettle();
      }

      Future<void> proceed() async {
        await tester.ensureVisible(find.text('Continue to glove'));
        await tester.tap(find.text('Continue to glove'));
        await tester.pumpAndSettle();
      }

      for (final entry in {
        'Patient ID': 'PAT-EMAIL',
        'Full name': 'Email patient',
        'Phone number': '01234567890',
        'Area / locality': 'Test area',
        'City': 'Test city',
        'State': 'Test state',
      }.entries) {
        await fill(entry.key, entry.value);
      }
      await proceed();
      expect(provider.preparedPatient, isNull);
      expect(provider.isConnected, isFalse);
      expect(store.opened, isEmpty);
      await fill('Mail address', 'invalid address');
      await proceed();
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      expect(provider.preparedPatient, isNull);
      await fill('Mail address', 'doctor@example.test');
      await proceed();
      expect(find.text('Open intake'), findsOneWidget);
      expect(provider.preparedPatient?.mailAddress, 'doctor@example.test');
      expect(provider.isConnected, isFalse);
      expect(store.opened, isEmpty);
      link = SerialLink();
      await tester.runAsync(() => provider.connectToDevice(device));
      expect(provider.patientId, 'PAT-EMAIL');
      expect(store.profiles.single.mailAddress, 'doctor@example.test');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'mail sends for the loaded patient and prevents duplicate requests',
    (tester) async {
      store.histories['PAT-001'] = [
        PatientRecordingSummary(
          id: 'first',
          startedAt: DateTime.utc(2026),
          endedAt: null,
          readingCount: 1,
        ),
      ];
      store.mailGate = Completer<String>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PatientHistoryView(store: store, activePatient: 'PAT-001'),
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await tester.pumpAndSettle();
      final send = find.widgetWithText(OutlinedButton, 'Send to mail');
      expect(tester.widget<OutlinedButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pump();
      expect(store.mailedPatients, ['PAT-001']);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Sending mail…'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Export CSV'),
            )
            .onPressed,
        isNull,
      );
      store.mailGate!.complete('doctor@example.test');
      await tester.pumpAndSettle();
      expect(
        find.text('CSV report sent to doctor@example.test.'),
        findsOneWidget,
      );
      store.mailGate = null;
      store.mailError = const PatientStoreException(
        503,
        code: 'mail_not_configured',
      );
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Email delivery is not configured. Ask the administrator to set up the mail server.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('CSV report sent to doctor@example.test.'),
        findsNothing,
      );
    },
  );

  test(
    'requires an ID and never uploads earlier or later connection frames',
    () async {
      expect(provider.needsPatient, isTrue);
      receive('2,2,2,2,2,25\n1,1,1,');
      expect(provider.currentData, isNull);
      expect(provider.startSession(), isFalse);
      expect(
        await provider.assignPatient(profile('PAT-001', city: '')),
        isFalse,
      );
      expect(store.opened, isEmpty);
      expect(await provider.assignPatient(profile('PAT-001')), isTrue);
      receive('1,1,99\n91,1,1,1,1,999\n1,2,3,4,5,120\n');
      expect(await provider.assignPatient(profile('PAT-002')), isFalse);
      expect(provider.startSession(), isTrue);
      receive('10,20,30,40,50,200\n');
      expect(await provider.stopSession(), isTrue);
      expect(await StorageService().getSessions(), isEmpty);

      final ended = provider.disconnect();
      receive('1,2,3,4,5,999\n');
      await ended;
      final first = store.opened.single;
      expect(store.saved[first.id]!.map((reading) => reading.sensor.grip), [
        120,
        200,
      ]);
      expect(store.saved[first.id]!.map((reading) => reading.sequence), [1, 2]);
      expect(
        store.saved[first.id]!.every((reading) => reading.calibrated),
        isTrue,
      );
      expect(store.closed, [first]);
      expect(store.exercises.single.$1, first);
      expect(store.exercises.single.$2.readingCount, 1);
      expect(provider.patientId, isNull);

      link = SerialLink();
      expect(await provider.connectToDevice(device), isTrue);
      receive('0,0,0,0,0,999\n');
      expect(await provider.assignPatient(profile('PAT-002')), isTrue);
      receive('1,2,3,4,5,456\n');
      await provider.disconnect();
      final second = store.opened.last;
      expect(first.id, isNot(second.id));
      expect(second.patientId, 'PAT-002');
      expect(store.saved[second.id]!.single.sensor.grip, 456);
      expect(store.saved[second.id]!.single.sequence, 1);
    },
  );

  test(
    'failed writes retain original patient and sequence after reconnect',
    () async {
      expect(await provider.assignPatient(profile('PAT-001')), isTrue);
      receive('1,2,3,4,5,100\n');
      store.failAppend = true;
      await recorder.flush();
      expect(recorder.isDelayed, isTrue);
      expect(recorder.waitingCount, 1);
      await provider.disconnect();

      link = SerialLink();
      expect(await provider.connectToDevice(device), isTrue);
      expect(await provider.assignPatient(profile('PAT-002')), isTrue);
      receive('1,2,3,4,5,200\n');
      store.failAppend = false;
      await provider.disconnect();
      final [first, second] = store.opened;
      expect(store.saved[first.id]!.single.sensor.grip, 100);
      expect(store.saved[second.id]!.single.sensor.grip, 200);
      expect(store.closed, [first, second]);
      expect(recorder.waitingCount, 0);
      expect(recorder.isDelayed, isFalse);
    },
  );

  test(
    'an ID response arriving after disconnect cannot attach to the next link',
    () async {
      final delayed = Completer<void>();
      store.openGate = delayed.future;
      final assign = provider.assignPatient(profile('PAT-001'));
      await provider.disconnect();
      expect(store.closed, [store.opened.single]);

      link = SerialLink();
      expect(await provider.connectToDevice(device), isTrue);
      delayed.complete();
      expect(await assign, isFalse);
      expect(provider.needsPatient, isTrue);
      receive('1,2,3,4,5,200\n');
      expect(store.saved, isEmpty);
    },
  );

  test('editing an uncertain intake uses a new recording ID', () async {
    store.openError = const PatientStoreException(503);
    expect(await provider.assignPatient(profile('PAT-001')), isFalse);
    receive('1,2,3,4,5,999\n');
    expect(await provider.assignPatient(profile('PAT-001')), isFalse);
    expect(store.opened[0], same(store.opened[1]));
    expect(provider.needsPatient, isTrue);

    store.openError = null;
    expect(
      await provider.assignPatient(profile('PAT-001', city: 'Updated city')),
      isTrue,
    );
    receive('1,2,3,4,5,349\n');
    await provider.disconnect();
    expect(store.opened.last.id, isNot(store.opened.first.id));
    expect(store.profiles.last.city, 'Updated city');
    expect(store.closed, [store.opened.first, store.opened.last]);
    expect(store.saved[store.opened.last.id]!.single.sensor.grip, 349);
    expect(store.saved.containsKey(store.opened.first.id), isFalse);
  });

  testWidgets(
    'intake gates recording and clears patient details when the ID changes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = const FakeViewPadding(top: 40);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      store.knownProfile = profile('PAT-001');
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: const MaterialApp(home: AppShell()),
        ),
      );
      expect(find.text('Patient intake'), findsOneWidget);

      Finder field(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );
      Future<void> fill(String label, String value) async {
        final target = field(label);
        await tester.ensureVisible(target);
        await tester.enterText(target, value);
        await tester.pumpAndSettle();
      }

      Future<void> press(String label) async {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await fill('Patient ID', 'PAT-001');
      await press('Load saved details');
      expect(
        tester.widget<TextField>(field('Full name')).controller!.text,
        'Test patient',
      );
      await fill('Patient ID', 'PAT-002');
      expect(
        tester.widget<TextField>(field('Full name')).controller!.text,
        isEmpty,
      );
      await fill('Full name', 'Other patient draft');
      await fill('Phone number', '01234567891');
      await fill('Patient ID', 'PAT-003');
      for (final label in ['Full name', 'Phone number']) {
        expect(
          tester.widget<TextField>(field(label)).controller!.text,
          isEmpty,
        );
      }
      await press('Save and start recording');
      expect(find.text('Review the highlighted fields above.'), findsOneWidget);
      expect(store.opened, isEmpty);
      receive('1,2,3,4,5,999\n');
      expect(provider.currentData, isNull);

      final values = {
        'Full name': 'Intake fixture',
        'Phone number': '01234567890',
        'Mail address': 'doctor@example.test',
        'Area / locality': 'Test area',
        'City': 'Test city',
        'State': 'Test state',
        'Helping family member’s name': 'Family fixture',
        'Family member’s phone': '09876543210',
        'Physiotherapist’s name': 'Physio fixture',
        'Physiotherapist’s phone': '+91 90000 00000',
        'Previous supervising doctor’s name': 'Doctor fixture',
      };
      for (final entry in values.entries) {
        await fill(entry.key, entry.value);
      }
      await press('Save and start recording');
      final status = find.text('Recording for patient PAT-003');
      expect(status, findsOneWidget);
      expect(tester.getTopLeft(status).dy, greaterThanOrEqualTo(40));
      final saved = store.profiles.single;
      expect(saved.patientId, 'PAT-003');
      expect(saved.phone, '01234567890');
      expect(saved.familyMemberName, 'Family fixture');
      expect(saved.familyMemberPhone, '09876543210');
      expect(saved.physiotherapistName, 'Physio fixture');
      expect(saved.physiotherapistPhone, '+91 90000 00000');
      expect(saved.previousDoctorName, 'Doctor fixture');
      await tester.runAsync(() async => provider.disconnect());
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'patient export follows the loaded ID and disables stale or empty exports',
    (tester) async {
      final startedAt = DateTime.utc(2026);
      store.histories['PAT-001'] = [
        PatientRecordingSummary(
          id: 'first',
          startedAt: startedAt,
          endedAt: null,
          readingCount: 1,
        ),
      ];
      store.histories['PAT-002'] = [
        PatientRecordingSummary(
          id: 'second',
          startedAt: startedAt,
          endedAt: null,
          readingCount: 5,
        ),
      ];
      final saved = Completer<Uri?>();
      final files = <(String, String)>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: PatientHistoryView(
              store: store,
              saveCsv: (name, contents) async {
                files.add((name, await utf8.decoder.bind(contents).join()));
                return files.length == 1 ? saved.future : null;
              },
            ),
          ),
        ),
      );
      final input = find.byType(TextField);
      final export = find.text('Export CSV');
      bool exportEnabled() =>
          tester
              .widget<OutlinedButton>(
                find.ancestor(
                  of: export,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is OutlinedButton,
                  ),
                ),
              )
              .onPressed !=
          null;

      expect(exportEnabled(), isFalse);
      await tester.enterText(input, 'PAT-001');
      await tester.tap(find.text('Load recordings'));
      await tester.pumpAndSettle();
      expect(exportEnabled(), isTrue);
      await tester.tap(export);
      await tester.pump();
      expect(find.text('Exporting…'), findsOneWidget);
      expect(tester.widget<TextField>(input).enabled, isFalse);
      expect(store.exports, ['PAT-001']);
      saved.complete(Uri.file('patient-PAT-001-hand-readings.csv'));
      await tester.pumpAndSettle();
      expect(find.text('Hand readings export ready.'), findsOneWidget);

      await tester.enterText(input, 'PAT-002');
      await tester.pump();
      expect(exportEnabled(), isFalse);
      expect(find.text('Hand readings export ready.'), findsNothing);
      await tester.tap(find.text('Load recordings'));
      await tester.pumpAndSettle();
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(store.exports, ['PAT-001', 'PAT-002']);
      expect(files, [
        ('patient-PAT-001-hand-readings.csv', 'patient_id\r\nPAT-001\r\n'),
        ('patient-PAT-002-hand-readings.csv', 'patient_id\r\nPAT-002\r\n'),
      ]);
      expect(find.text('Hand readings export ready.'), findsNothing);

      await tester.enterText(input, 'EMPTY');
      await tester.tap(find.text('Load recordings'));
      await tester.pumpAndSettle();
      expect(exportEnabled(), isFalse);
    },
  );
}

class _PatientStore implements PatientStore, PatientMailStore {
  final opened = <PatientRecordingRef>[];
  final closed = <PatientRecordingRef>[];
  final saved = <String, List<PatientReading>>{};
  final exercises = <(PatientRecordingRef, RehabSession)>[];
  final profiles = <PatientProfile>[];
  final histories = <String, List<PatientRecordingSummary>>{};
  final exports = <String>[];
  final mailedPatients = <String>[];
  Completer<String>? mailGate;
  PatientStoreException? mailError;
  PatientProfile? knownProfile;
  Future<void>? openGate;
  PatientStoreException? openError;
  bool failAppend = false;

  @override
  Future<PatientProfile?> lookupProfile(String patientId) async =>
      knownProfile?.patientId == patientId ? knownProfile : null;

  @override
  Future<void> open(
    PatientRecordingRef recording,
    PatientProfile profile,
  ) async {
    expect(profile.patientId, recording.patientId);
    opened.add(recording);
    profiles.add(profile);
    await openGate;
    if (openError case final error?) throw error;
  }

  @override
  Future<void> append(
    PatientRecordingRef recording,
    List<PatientReading> readings,
  ) async {
    if (failAppend) throw StateError('Database unavailable');
    expect(closed, isNot(contains(recording)));
    saved.putIfAbsent(recording.id, () => []).addAll(readings);
  }

  @override
  Future<void> end(PatientRecordingRef recording) async =>
      closed.add(recording);

  @override
  Future<void> saveExercise(
    PatientRecordingRef recording,
    RehabSession session,
  ) async {
    exercises.add((recording, session));
  }

  @override
  Future<List<PatientRecordingSummary>> history(String patientId) async =>
      histories[patientId] ?? [];

  @override
  Stream<Uint8List> exportReadings(String patientId) {
    exports.add(patientId);
    return Stream.value(
      Uint8List.fromList(utf8.encode('patient_id\r\n$patientId\r\n')),
    );
  }

  @override
  Future<String> emailReadings(String patientId) async {
    mailedPatients.add(patientId);
    if (mailError case final error?) throw error;
    return mailGate?.future ?? 'doctor@example.test';
  }

  @override
  Future<PatientAnalysis> reanalyze(PatientRecordingRef recording) =>
      throw UnimplementedError();
}
