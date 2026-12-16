import 'dart:async';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../models/patient_recording.dart';
import '../providers/glove_data_provider.dart';
import '../services/patient_csv_file.dart';
import '../services/patient_store.dart';
import '../widgets/app_components.dart';
import '../widgets/patient_recording_widgets.dart';
import 'patient_assignment_screen.dart';

class PatientHistoryScreen extends StatelessWidget {
  const PatientHistoryScreen({super.key, required this.store});

  final PatientStore store;

  @override
  Widget build(BuildContext context) {
    final (needsPatient, patient) = context.select(
      (GloveDataProvider p) => (p.needsPatient, p.patientId),
    );
    if (needsPatient) return const PatientAssignmentScreen();

    return Scaffold(
      appBar: AppBar(title: Text(context.strings.patientHistory)),
      body: ResponsivePage(
        child: PatientHistoryView(store: store, activePatient: patient),
      ),
    );
  }
}

class PatientHistoryView extends StatefulWidget {
  const PatientHistoryView({
    super.key,
    required this.store,
    this.activePatient,
    this.saveCsv = savePatientCsv,
  });

  final PatientStore store;
  final String? activePatient;
  final Future<Uri?> Function(String fileName, Stream<Uint8List> contents)
  saveCsv;

  @override
  State<PatientHistoryView> createState() => _PatientHistoryViewState();
}

class _PatientHistoryViewState extends State<PatientHistoryView> {
  final _form = GlobalKey<FormState>();
  final _id = TextEditingController();
  String? _loadedId;
  List<PatientRecordingSummary> _recordings = [];
  PatientAnalysis? _analysis;
  bool _loading = false, _analyzing = false;
  bool _exporting = false;
  bool _mailing = false;
  String? _mailedTo, _mailError;
  bool? _exportSucceeded;
  bool _historyFailed = false, _analysisFailed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.activePatient case final String id) unawaited(_load(id));
  }

  @override
  void didUpdateWidget(PatientHistoryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePatient != widget.activePatient) {
      _id.clear();
      _reset();
      if (widget.activePatient case final String id) unawaited(_load(id));
    }
  }

  void _reset() {
    _request++;
    _loadedId = null;
    _recordings = [];
    _analysis = null;
    _loading = _analyzing = _historyFailed = _analysisFailed = false;
    _exportSucceeded = null;
    _mailedTo = _mailError = null;
  }

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  void _submit() {
    if (_loading || _exporting || _mailing) return;
    if (widget.activePatient case final String id) {
      unawaited(_load(id));
    } else if (_form.currentState?.validate() ?? false) {
      unawaited(_load(_id.text.trim()));
    }
  }

  Future<void> _load(String id) async {
    setState(() {
      _reset();
      _loading = true;
    });
    final request = _request;
    try {
      final recordings = await widget.store.history(id);
      if (!mounted || request != _request) return;
      setState(() {
        _loadedId = id;
        _recordings = recordings;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _historyFailed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _reanalyze(String recordingId) async {
    final id = _loadedId;
    if (id == null || _analyzing) return;
    final request = ++_request;
    setState(() {
      _analyzing = true;
      _analysis = null;
      _analysisFailed = false;
    });
    try {
      final data = await widget.store.reanalyze(
        PatientRecordingRef(id: recordingId, patientId: id),
      );
      if (mounted && request == _request) setState(() => _analysis = data);
    } catch (_) {
      if (mounted && request == _request) {
        setState(() => _analysisFailed = true);
      }
    } finally {
      if (mounted && request == _request) setState(() => _analyzing = false);
    }
  }

  Future<void> _export() async {
    final id = _loadedId;
    if (id == null ||
        _recordings.isEmpty ||
        _loading ||
        _exporting ||
        _mailing) {
      return;
    }
    setState(() {
      _exporting = true;
      _exportSucceeded = null;
    });
    bool? succeeded;
    try {
      final saved = await widget.saveCsv(
        'patient-$id-hand-readings.csv',
        widget.store.exportReadings(id),
      );
      if (saved != null) succeeded = true;
    } catch (_) {
      succeeded = false;
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          if (_loadedId == id) _exportSucceeded = succeeded;
        });
      }
    }
  }

  Future<void> _sendMail() async {
    final id = _loadedId;
    final store = widget.store;
    if (id == null ||
        store is! PatientMailStore ||
        _recordings.isEmpty ||
        _loading ||
        _exporting ||
        _mailing) {
      return;
    }
    setState(() {
      _mailing = true;
      _mailedTo = _mailError = null;
    });
    try {
      final address = await (store as PatientMailStore).emailReadings(id);
      if (mounted && _loadedId == id) setState(() => _mailedTo = address);
    } catch (error) {
      if (mounted && _loadedId == id) {
        setState(
          () => _mailError = error is PatientStoreException
              ? error.code ?? 'mail_delivery_failed'
              : 'mail_delivery_failed',
        );
      }
    } finally {
      if (mounted) setState(() => _mailing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    return ListView(
      key: const PageStorageKey('patient-recordings'),
      padding: const EdgeInsets.only(top: 4, bottom: 28),
      children: [
        ClinicalCard(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.activePatient case final String patient) ...[
                  Text(
                    '${strings.patientId} $patient',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                ] else
                  PatientIdField(
                    controller: _id,
                    onSubmit: _submit,
                    enabled: !_exporting && !_mailing,
                    onChanged: (_) => setState(_reset),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loading || _exporting || _mailing
                          ? null
                          : _submit,
                      icon: const Icon(Icons.history_rounded),
                      label: Text(strings.loadPatientHistory),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          _loadedId == null ||
                              _recordings.isEmpty ||
                              _exporting ||
                              _mailing
                          ? null
                          : _export,
                      icon: const Icon(Icons.file_download_outlined),
                      label: Text(
                        _exporting
                            ? strings.exportingPatientReadings
                            : strings.exportFile,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          _loadedId == null ||
                              _recordings.isEmpty ||
                              _exporting ||
                              _mailing ||
                              widget.store is! PatientMailStore
                          ? null
                          : _sendMail,
                      icon: _mailing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.mail_outline_rounded),
                      label: Text(
                        _mailing ? strings.sendingMail : strings.sendToMail,
                      ),
                    ),
                  ],
                ),
                if (_mailedTo != null || _mailError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _mailedTo != null
                            ? strings.patientMailSent(_mailedTo!)
                            : switch (_mailError) {
                                'mail_not_configured' =>
                                  strings.patientMailNotConfigured,
                                'mail_address_missing' =>
                                  strings.patientMailMissingAddress,
                                _ => strings.patientMailFailed,
                              },
                      ),
                    ),
                  ),
                if (_exportSucceeded case final bool succeeded)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        succeeded
                            ? strings.patientExportReady
                            : strings.patientExportFailed,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_loading || _analyzing || _exporting)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(),
          ),
        if (_historyFailed || _analysisFailed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _historyFailed
                    ? strings.historyLoadFailed
                    : strings.analysisFailed,
              ),
            ),
          ),
        if (_analysis case final PatientAnalysis result) ...[
          const SizedBox(height: 12),
          _AnalysisCard(result: result),
        ],
        if (_loadedId != null && _recordings.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(strings.noPatientRecordings),
          ),
        for (final row in _recordings)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ClinicalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _localTime(context, row.startedAt),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${row.readingCount} ${strings.readings}'),
                  if (row.endedAt == null) Text(strings.openRecording),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _analyzing ? null : () => _reanalyze(row.id),
                    icon: const Icon(Icons.analytics_outlined),
                    label: Text(strings.reanalyze),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String _localTime(BuildContext context, DateTime time) =>
    DateFormat.yMMMd(context.strings.localeName)
        .add_jm()
        .format(time.toLocal());

class _AnalysisCard extends StatelessWidget {
  const _AnalysisCard({required this.result});

  final PatientAnalysis result;

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final current = result.current;
    final previous = result.previous;
    String number(num? value) => value == null
        ? '—'
        : value is int
        ? value.toString()
        : value.toStringAsFixed(1);
    String duration(Duration value) =>
        strings.sessionDuration(value.inMinutes, value.inSeconds % 60);
    DataRow metric(String label, String shown, String? prior) => DataRow(
      cells: [
        DataCell(Text(label)),
        DataCell(Text(shown)),
        if (previous != null) DataCell(Text(prior ?? '—')),
      ],
    );

    return ClinicalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: strings.reanalysisTitle),
          const SizedBox(height: 8),
          Text(strings.analysisCalibrationHint),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 22,
              headingRowHeight: 64,
              columns: [
                const DataColumn(label: SizedBox.shrink()),
                DataColumn(
                  label: Text(
                    '${strings.currentRecording}\n${_localTime(context, current.summary.startedAt)}',
                  ),
                ),
                if (previous != null)
                  DataColumn(
                    label: Text(
                      '${strings.previousRecording}\n${_localTime(context, previous.summary.startedAt)}',
                    ),
                  ),
              ],
              rows: [
                metric(
                  strings.readings,
                  number(current.summary.readingCount),
                  number(previous?.summary.readingCount),
                ),
                metric(
                  strings.calibratedReadings,
                  number(current.calibratedReadingCount),
                  number(previous?.calibratedReadingCount),
                ),
                metric(
                  strings.elapsedTime,
                  duration(current.duration),
                  previous == null ? null : duration(previous.duration),
                ),
                metric(
                  strings.peakGripAdc,
                  number(current.maxGrip),
                  number(previous?.maxGrip),
                ),
                metric(
                  strings.averageGripAdc,
                  number(current.averageGrip),
                  number(previous?.averageGrip),
                ),
                metric(
                  strings.averageMovement,
                  number(current.averageMovement),
                  number(previous?.averageMovement),
                ),
                for (var finger = 0; finger < 5; finger++)
                  metric(
                    strings.fingerName(finger),
                    number(current.fingerAverages?[finger]),
                    number(previous?.fingerAverages?[finger]),
                  ),
              ],
            ),
          ),
          if (result.exercises.isNotEmpty) ...[
            const SizedBox(height: 18),
            SectionHeader(title: strings.timedExercise),
            for (final exercise in result.exercises)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(_localTime(context, exercise.startTime)),
                subtitle: Text(
                  '${duration(exercise.duration)} · ${exercise.readingCount} ${strings.readings}',
                ),
                trailing: Text('${strings.peakGripAdc} ${exercise.maxGrip}'),
              ),
          ],
        ],
      ),
    );
  }
}
