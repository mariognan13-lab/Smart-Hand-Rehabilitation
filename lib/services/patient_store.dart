import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/patient_profile.dart';
import '../models/patient_recording.dart';
import '../models/rehab_session.dart';

abstract interface class PatientStore {
  Future<PatientProfile?> lookupProfile(String patientId);
  Future<void> open(PatientRecordingRef recording, PatientProfile profile);
  Future<void> append(
    PatientRecordingRef recording,
    List<PatientReading> readings,
  );
  Future<void> end(PatientRecordingRef recording);
  Future<void> saveExercise(
    PatientRecordingRef recording,
    RehabSession session,
  );
  Future<List<PatientRecordingSummary>> history(String patientId);
  Stream<Uint8List> exportReadings(String patientId);
  Future<PatientAnalysis> reanalyze(PatientRecordingRef recording);
}

abstract interface class PatientMailStore {
  Future<String> emailReadings(String patientId);
}

class MySqlPatientStore implements PatientStore, PatientMailStore {
  MySqlPatientStore({required this._baseUrl});

  final Uri _baseUrl;

  http.Request _request(String method, String path, Map<String, Object> body) =>
      http.Request(method, _baseUrl.resolve('/api/$path'))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);

  Future<String> _send(
    String method,
    String path,
    Map<String, Object> body, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = http.Client();
    try {
      final response = await client
          .send(_request(method, path, body))
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String? code;
        if (response.headers['content-type']?.contains('application/json') ??
            false) {
          try {
            final body = jsonDecode(utf8.decode(response.bodyBytes));
            if (body case {'error': final String value}) code = value;
          } on FormatException {
            // An intermediary can return a non-JSON response.
          }
        }
        throw PatientStoreException(response.statusCode, code: code);
      }
      return utf8.decode(response.bodyBytes);
    } on TimeoutException {
      throw const PatientStoreConnectionException();
    } on http.ClientException {
      throw const PatientStoreConnectionException();
    } finally {
      client.close();
    }
  }

  @override
  Future<PatientProfile?> lookupProfile(String patientId) async {
    final source = await _send('POST', 'patient-profile', {
      'patientId': patientId,
    });
    final response = jsonDecode(source) as Map<String, dynamic>;
    final profile = response['profile'] as Map<String, dynamic>?;
    return profile == null ? null : PatientProfile.fromJson(patientId, profile);
  }

  @override
  Future<void> open(
    PatientRecordingRef recording,
    PatientProfile profile,
  ) async {
    if (profile.patientId != recording.patientId) {
      throw ArgumentError('The patient profile must match the recording.');
    }
    final path = 'recordings/${recording.id}';
    final body = {
      'patientId': recording.patientId,
      'profile': profile.toJson(),
    };
    const timeout = Duration(seconds: 15);
    try {
      await _send('PUT', path, body, timeout: timeout);
    } on PatientStoreConnectionException {
      // The server may have saved the intake before its reply was lost.
      // Keep the original recording ID and patient details when retrying.
      await _send('PUT', path, body, timeout: timeout);
    }
  }

  @override
  Future<void> append(
    PatientRecordingRef recording,
    List<PatientReading> readings,
  ) async {
    await _send('POST', 'recordings/${recording.id}/readings', {
      'patientId': recording.patientId,
      'readings': readings.map((reading) => reading.toJson()).toList(),
    });
  }

  @override
  Future<void> end(PatientRecordingRef recording) async {
    await _send('PUT', 'recordings/${recording.id}/end', {
      'patientId': recording.patientId,
    });
  }

  @override
  Future<void> saveExercise(
    PatientRecordingRef recording,
    RehabSession session,
  ) async {
    await _send('PUT', 'recordings/${recording.id}/exercises/${session.id}', {
      'patientId': recording.patientId,
      'startedAt': recordingTimestamp(session.startTime),
      'durationSeconds': session.duration.inSeconds,
      'maxGrip': session.maxGrip,
      'averageMovement': session.averageMovement,
      'readingCount': session.readingCount,
    });
  }

  @override
  Future<List<PatientRecordingSummary>> history(String patientId) async {
    final source = await _send('POST', 'patient-history', {
      'patientId': patientId,
    });
    final response = jsonDecode(source) as Map<String, dynamic>;
    return (response['recordings'] as List<dynamic>)
        .map(
          (row) =>
              PatientRecordingSummary.fromJson(row as Map<String, dynamic>),
        )
        .toList(growable: false);
  }

  @override
  Stream<Uint8List> exportReadings(String patientId) async* {
    final client = http.Client();
    try {
      final request = _request('POST', 'patient-export', {
        'patientId': patientId,
      })..headers['Accept'] = 'text/csv';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 ||
          response.headers['content-type']?.split(';').first != 'text/csv') {
        throw PatientStoreException(response.statusCode);
      }
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        yield chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      }
    } finally {
      client.close();
    }
  }

  @override
  Future<String> emailReadings(String patientId) async {
    final source = await _send('POST', 'patient-mail', {
      'patientId': patientId,
    }, timeout: const Duration(seconds: 60));
    return (jsonDecode(source) as Map<String, dynamic>)['mailAddress']
        as String;
  }

  @override
  Future<PatientAnalysis> reanalyze(PatientRecordingRef recording) async {
    final source = await _send('POST', 'recordings/${recording.id}/analysis', {
      'patientId': recording.patientId,
    });
    return PatientAnalysis.fromJson(jsonDecode(source) as Map<String, dynamic>);
  }
}

class PatientStoreConnectionException implements Exception {
  const PatientStoreConnectionException();

  @override
  String toString() => 'Could not reach the Smart Glove server.';
}

class PatientStoreException implements Exception {
  const PatientStoreException(this.statusCode, {this.code});

  final int statusCode;
  final String? code;

  @override
  String toString() => 'Patient database request failed (HTTP $statusCode).';
}
