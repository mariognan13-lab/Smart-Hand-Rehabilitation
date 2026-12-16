import 'patient_recording.dart';

const patientProfileTextLimit = 120;
const patientPhoneLimit = 32;
const patientMailLimit = 254;
final _mail = RegExp(
  r'^[a-zA-Z0-9.!#$%&\x27*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?)+$',
);

bool isPatientMailValid(String value) =>
    value.length <= patientMailLimit &&
    !_controlCharacters.hasMatch(value) &&
    value.split('@').first.length <= 64 &&
    !value.startsWith('.') &&
    !value.contains('..') &&
    !value.contains('.@') &&
    _mail.hasMatch(value);
final _controlCharacters = RegExp(r'[\x00-\x1f\x7f]');
final _phone = RegExp(r'^\+?[0-9 ().-]+$');
final _nonDigits = RegExp(r'[^0-9]');

bool isPatientProfileTextValid(String value) =>
    value.isNotEmpty &&
    value.length <= patientProfileTextLimit &&
    !_controlCharacters.hasMatch(value);

bool isPatientPhoneValid(String value) {
  final digitCount = value.replaceAll(_nonDigits, '').length;
  return value.length <= patientPhoneLimit &&
      !_controlCharacters.hasMatch(value) &&
      _phone.hasMatch(value) &&
      digitCount >= 7 &&
      digitCount <= 15;
}

class PatientProfile {
  const PatientProfile({
    required this.patientId,
    required this.name,
    required this.phone,
    required this.area,
    required this.city,
    required this.state,
    this.mailAddress,
    this.familyMemberName,
    this.familyMemberPhone,
    this.physiotherapistName,
    this.physiotherapistPhone,
    this.previousDoctorName,
    this.revision,
  });

  factory PatientProfile.fromJson(
    String patientId,
    Map<String, dynamic> json,
  ) => PatientProfile(
    patientId: patientId,
    name: json['name'] as String,
    phone: json['phone'] as String,
    area: json['area'] as String,
    city: json['city'] as String,
    state: json['state'] as String,
    mailAddress: json['mailAddress'] as String?,
    familyMemberName: json['familyMemberName'] as String?,
    familyMemberPhone: json['familyMemberPhone'] as String?,
    physiotherapistName: json['physiotherapistName'] as String?,
    physiotherapistPhone: json['physiotherapistPhone'] as String?,
    previousDoctorName: json['previousDoctorName'] as String?,
    revision: json['revision'] as int,
  );

  final String patientId;
  final String name, phone, area, city, state;
  final String? mailAddress;
  final String? familyMemberName, familyMemberPhone;
  final String? physiotherapistName, physiotherapistPhone;
  final String? previousDoctorName;
  final int? revision;

  bool get isValid =>
      isPatientIdValid(patientId) &&
      [
        name,
        area,
        city,
        state,
        familyMemberName,
        physiotherapistName,
        previousDoctorName,
      ].whereType<String>().every(isPatientProfileTextValid) &&
      isPatientPhoneValid(phone) &&
      (mailAddress == null || isPatientMailValid(mailAddress!)) &&
      (familyMemberPhone == null ||
          (familyMemberName != null &&
              isPatientPhoneValid(familyMemberPhone!))) &&
      (physiotherapistPhone == null ||
          (physiotherapistName != null &&
              isPatientPhoneValid(physiotherapistPhone!)));

  Map<String, Object?> toJson() => {
    'revision': revision,
    'name': name,
    'phone': phone,
    'area': area,
    'city': city,
    'state': state,
    'mailAddress': mailAddress,
    'familyMemberName': familyMemberName,
    'familyMemberPhone': familyMemberPhone,
    'physiotherapistName': physiotherapistName,
    'physiotherapistPhone': physiotherapistPhone,
    'previousDoctorName': previousDoctorName,
  };
}
