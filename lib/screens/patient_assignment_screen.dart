import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../models/patient_profile.dart';
import '../models/patient_recording.dart';
import '../providers/glove_data_provider.dart';
import '../widgets/app_components.dart';
import '../widgets/patient_recording_widgets.dart';

enum _Field {
  name,
  phone,
  area,
  city,
  state,
  mailAddress,
  familyName,
  familyPhone,
  physiotherapistName,
  physiotherapistPhone,
  previousDoctor,
}

enum _LookupNotice { invalidId, newPatient, failed }

class PatientAssignmentScreen extends StatefulWidget {
  const PatientAssignmentScreen({super.key, this.beforeConnection = false});

  final bool beforeConnection;

  @override
  State<PatientAssignmentScreen> createState() =>
      _PatientAssignmentScreenState();
}

class _PatientAssignmentScreenState extends State<PatientAssignmentScreen> {
  final _form = GlobalKey<FormState>();
  final _patient = TextEditingController();
  final _inputs = {
    for (final field in _Field.values) field: TextEditingController(),
  };
  String _enteredPatientId = '';
  PatientProfile? _loadedProfile;
  _LookupNotice? _lookupNotice;
  bool _loading = false, _reviewFields = false, _showStartFailure = false;

  @override
  void initState() {
    super.initState();
    final provider = context.read<GloveDataProvider>();
    _showStartFailure = provider.patientStartFailure != null;
    final profile = provider.preparedPatient;
    if (profile != null) {
      _patient.text = _enteredPatientId = profile.patientId;
      _fillProfile(profile);
    }
  }

  void _fillProfile(PatientProfile profile) {
    _loadedProfile = profile;
    final values = {
      _Field.name: profile.name,
      _Field.phone: profile.phone,
      _Field.area: profile.area,
      _Field.city: profile.city,
      _Field.state: profile.state,
      _Field.mailAddress: profile.mailAddress,
      _Field.familyName: profile.familyMemberName,
      _Field.familyPhone: profile.familyMemberPhone,
      _Field.physiotherapistName: profile.physiotherapistName,
      _Field.physiotherapistPhone: profile.physiotherapistPhone,
      _Field.previousDoctor: profile.previousDoctorName,
    };
    for (final entry in values.entries) {
      _inputs[entry.key]!.text = entry.value ?? '';
    }
  }

  @override
  void dispose() {
    _patient.dispose();
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  String _value(_Field field) => _inputs[field]!.text.trim();

  String? _optional(_Field field) {
    final value = _value(field);
    return value.isEmpty ? null : value;
  }

  void _patientIdChanged(String value) {
    final id = value.trim();
    setState(() {
      if (_enteredPatientId.isNotEmpty && _enteredPatientId != id) {
        _loadedProfile = null;
        for (final input in _inputs.values) {
          input.clear();
        }
      }
      _enteredPatientId = id;
      _lookupNotice = null;
      _showStartFailure = false;
    });
  }

  Future<void> _load() async {
    final provider = context.read<GloveDataProvider>();
    if (_loading || provider.isConnecting || provider.assigningPatient) return;
    final id = _patient.text.trim();
    if (!isPatientIdValid(id)) {
      setState(() => _lookupNotice = _LookupNotice.invalidId);
      return;
    }
    final store = provider.patientRecorder?.store;
    if (store == null) return;
    setState(() {
      _loading = true;
      _lookupNotice = null;
      _reviewFields = false;
      _showStartFailure = false;
    });
    try {
      final profile = await store.lookupProfile(id);
      if (!mounted ||
          (!widget.beforeConnection && !provider.needsPatient) ||
          _patient.text.trim() != id) {
        return;
      }
      setState(() {
        _loadedProfile = profile;
        if (profile == null) {
          _lookupNotice = _LookupNotice.newPatient;
          return;
        }
        _fillProfile(profile);
      });
    } catch (_) {
      if (mounted) setState(() => _lookupNotice = _LookupNotice.failed);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _assign() async {
    final provider = context.read<GloveDataProvider>();
    if (_loading || provider.isConnecting || provider.assigningPatient) return;
    if (!_form.currentState!.validate()) {
      setState(() => _reviewFields = true);
      return;
    }
    setState(() {
      _reviewFields = false;
      _showStartFailure = true;
    });
    final profile = PatientProfile(
      patientId: _patient.text.trim(),
      revision: _loadedProfile?.revision,
      name: _value(_Field.name),
      phone: _value(_Field.phone),
      area: _value(_Field.area),
      city: _value(_Field.city),
      state: _value(_Field.state),
      mailAddress: _value(_Field.mailAddress),
      familyMemberName: _optional(_Field.familyName),
      familyMemberPhone: _optional(_Field.familyPhone),
      physiotherapistName: _optional(_Field.physiotherapistName),
      physiotherapistPhone: _optional(_Field.physiotherapistPhone),
      previousDoctorName: _optional(_Field.previousDoctor),
    );
    if (widget.beforeConnection) {
      if (provider.preparePatient(profile)) Navigator.of(context).pop(true);
    } else {
      await provider.assignPatient(profile);
    }
  }

  Widget _field(
    _Field field,
    String label, {
    required bool enabled,
    bool requiredValue = false,
    bool phone = false,
    _Field? contactName,
  }) {
    final strings = context.strings;
    final mail = field == _Field.mailAddress;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: _inputs[field],
        enabled: enabled,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: phone || mail
            ? TextCapitalization.none
            : TextCapitalization.words,
        keyboardType: mail
            ? TextInputType.emailAddress
            : phone
            ? TextInputType.phone
            : TextInputType.text,
        textInputAction: TextInputAction.next,
        maxLength: mail
            ? patientMailLimit
            : phone
            ? patientPhoneLimit
            : patientProfileTextLimit,
        autovalidateMode: AutovalidateMode.onUnfocus,
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          labelText: label,
          counterText: '',
          helperText: mail ? strings.mailAddressHint : null,
        ),
        validator: (raw) {
          final value = raw?.trim() ?? '';
          if (value.isEmpty) {
            return requiredValue ? strings.patientFieldRequired : null;
          }
          if (contactName != null && _value(contactName).isEmpty) {
            return strings.patientContactNeedsName;
          }
          if (mail) {
            return isPatientMailValid(value)
                ? null
                : strings.patientInvalidMail;
          }
          if (phone) {
            return isPatientPhoneValid(value)
                ? null
                : strings.patientInvalidPhone;
          }
          return isPatientProfileTextValid(value)
              ? null
              : strings.patientInvalidText;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (connecting, saving, failure) = context.select(
      (GloveDataProvider p) =>
          (p.isConnecting, p.assigningPatient, p.patientStartFailure),
    );
    final busy = connecting || saving || _loading;
    final strings = context.strings;
    final lookupMessage = switch (_lookupNotice) {
      _LookupNotice.invalidId => strings.patientIdFormat,
      _LookupNotice.newPatient => strings.patientProfileNotFound,
      _LookupNotice.failed => strings.patientProfileLoadFailed,
      null => null,
    };
    final submitMessage = _reviewFields
        ? strings.reviewPatientFields
        : _showStartFailure
        ? switch (failure) {
            PatientStartFailure.profileConflict =>
              strings.patientProfileConflict,
            PatientStartFailure.connection =>
              strings.patientStartConnectionFailed,
            PatientStartFailure.accessDenied =>
              strings.patientStartAccessDenied,
            PatientStartFailure.database => strings.patientStartFailed,
            null => null,
          }
        : null;

    final patientDetails = ClinicalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: strings.patientDetails),
          const SizedBox(height: 14),
          PatientIdField(
            controller: _patient,
            onSubmit: _load,
            enabled: !busy,
            onChanged: _patientIdChanged,
          ),
          if (context.read<GloveDataProvider>().patientRecorder != null)
            OutlinedButton.icon(
              onPressed: busy ? null : _load,
              icon: const Icon(Icons.person_search_outlined),
              label: Text(strings.loadPatientDetails),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(),
            ),
          if (lookupMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(liveRegion: true, child: Text(lookupMessage)),
            ),
          _field(
            _Field.name,
            strings.patientName,
            enabled: !busy,
            requiredValue: true,
          ),
          _field(
            _Field.phone,
            strings.patientPhone,
            enabled: !busy,
            requiredValue: true,
            phone: true,
          ),
          _field(
            _Field.mailAddress,
            strings.mailAddress,
            enabled: !busy,
            requiredValue: true,
          ),
          _field(
            _Field.area,
            strings.patientArea,
            enabled: !busy,
            requiredValue: true,
          ),
          _field(
            _Field.city,
            strings.patientCity,
            enabled: !busy,
            requiredValue: true,
          ),
          _field(
            _Field.state,
            strings.patientState,
            enabled: !busy,
            requiredValue: true,
          ),
        ],
      ),
    );
    final careContacts = ClinicalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: strings.patientCareTeam,
            caption: strings.patientCareTeamHint,
          ),
          _field(_Field.familyName, strings.familyMemberName, enabled: !busy),
          _field(
            _Field.familyPhone,
            strings.familyMemberPhone,
            enabled: !busy,
            phone: true,
            contactName: _Field.familyName,
          ),
          _field(
            _Field.physiotherapistName,
            strings.physiotherapistName,
            enabled: !busy,
          ),
          _field(
            _Field.physiotherapistPhone,
            strings.physiotherapistPhone,
            enabled: !busy,
            phone: true,
            contactName: _Field.physiotherapistName,
          ),
          _field(
            _Field.previousDoctor,
            strings.previousDoctorName,
            enabled: !busy,
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: widget.beforeConnection
          ? AppBar(title: Text(strings.assignPatient))
          : null,
      body: ResponsivePage(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppPageHeader(
                  title: strings.assignPatient,
                  subtitle: widget.beforeConnection
                      ? strings.patientBeforeConnectionHint
                      : strings.assignPatientHint,
                ),
                const SizedBox(height: 16),
                const PatientRecordingStatus(),
                LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= 720) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: patientDetails),
                          const SizedBox(width: 16),
                          Expanded(child: careContacts),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        patientDetails,
                        const SizedBox(height: 14),
                        careContacts,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                if (submitMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(submitMessage),
                    ),
                  ),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () {
                        if (widget.beforeConnection) {
                          Navigator.of(context).pop(false);
                        } else {
                          context.read<GloveDataProvider>().disconnect();
                        }
                      },
                      child: Text(
                        widget.beforeConnection
                            ? strings.cancel
                            : strings.disconnectGlove,
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: busy ? null : _assign,
                      icon: const Icon(
                        Icons.fiber_manual_record_rounded,
                        size: 18,
                      ),
                      label: Text(
                        saving
                            ? strings.saving
                            : widget.beforeConnection
                            ? strings.continueToGlove
                            : strings.beginPatientRecording,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
