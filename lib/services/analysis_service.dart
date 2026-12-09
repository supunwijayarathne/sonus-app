import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/mock_data.dart';
import '../models/analysis_result.dart';

/// Sends a recording to the analysis service and returns the result.
///
/// The app only talks to this interface: [HttpAnalysisService] calls the
/// FastAPI service (`../sonus/service/`), [MockAnalysisService] returns canned
/// results (widget tests, or `--dart-define=ANALYSIS_URL=mock`).
abstract class AnalysisService {
  /// Throws [AnalysisException] when no result could be produced.
  Future<AnalysisResult> analyze({
    required String text,
    required String audioPath,
  });
}

/// The service the app uses. Set in main(); tests keep the mock.
AnalysisService analysisService = MockAnalysisService();

/// Where the analysis service runs, when fixed at build time:
///   flutter run --dart-define=ANALYSIS_URL=http://10.0.2.2:8000   (laptop, emulator)
///   flutter run --dart-define=ANALYSIS_URL=mock                   (no server)
/// Empty (the default): the address published in Firestore (config/service)
/// by the laptop's start script, so phones find the current tunnel address.
const analysisUrl = String.fromEnvironment('ANALYSIS_URL');

/// The emulator's address for the laptop, used when nothing is published.
final emulatorUrl = Uri.parse('http://10.0.2.2:8000');

/// The service named by [analysisUrl]. [lookUpUrl] reads the published
/// address; [idToken] gives the signed-in user's Firebase ID token, which the
/// service checks when it is reachable from the internet.
AnalysisService analysisServiceFromConfig({
  required AddressSource lookUpUrl,
  IdTokenSource? idToken,
}) {
  if (analysisUrl == 'mock') return MockAnalysisService();
  if (analysisUrl.isNotEmpty) {
    return HttpAnalysisService(Uri.parse(analysisUrl), idToken: idToken);
  }
  return HttpAnalysisService.lookUp(lookUpUrl, idToken: idToken);
}

/// Returns the current user's ID token, or null when nobody is signed in.
typedef IdTokenSource = Future<String?> Function();

/// Returns the service's current address.
typedef AddressSource = Future<Uri> Function();

/// A recording that could not be analysed, with a message for the user.
class AnalysisException implements Exception {
  const AnalysisException(this.message);

  final String message;

  static const unreachable =
      'The analysis service could not be reached. Please check your '
      'connection and record again.';
  static const failed =
      'The recording could not be analysed. Please record again.';
  static const signIn =
      'Your sign-in has expired. Please sign out, sign in again and record '
      'again.';

  @override
  String toString() => message;
}

/// `POST /analyze` (multipart: the recording file + the Sinhala text).
///
/// The hosted service only answers signed-in Sonus users, so the request
/// carries the user's Firebase ID token (`Authorization: Bearer ...`).
class HttpAnalysisService implements AnalysisService {
  /// A fixed address.
  HttpAnalysisService(Uri baseUrl, {http.Client? client, this.idToken})
    : _address = (() async => baseUrl),
      _client = client ?? http.Client();

  /// An address looked up before each request (it can change while the app
  /// runs, e.g. when the laptop's tunnel restarts).
  HttpAnalysisService.lookUp(
    AddressSource address, {
    http.Client? client,
    this.idToken,
  }) : _address = address,
       _client = client ?? http.Client();

  final AddressSource _address;
  final http.Client _client;
  final IdTokenSource? idToken;

  /// The model runs on a CPU (~3 s per recording); allow for a slow network.
  static const timeout = Duration(seconds: 60);

  /// Wakes the service up early (a hosted service may sleep when unused), so
  /// it is ready by the time the user has recorded. Errors are ignored:
  /// [analyze] reports them if the service is still not there.
  Future<void> warmUp() async {
    try {
      final base = await _address();
      await _client.get(base.resolve('/health')).timeout(timeout);
    } catch (_) {}
  }

  @override
  Future<AnalysisResult> analyze({
    required String text,
    required String audioPath,
  }) async {
    final Uri base;
    try {
      base = await _address();
    } catch (_) {
      throw const AnalysisException(AnalysisException.unreachable);
    }
    final request = http.MultipartRequest('POST', base.resolve('/analyze'))
      ..fields['text'] = text
      ..files.add(await http.MultipartFile.fromPath('audio', audioPath));
    final token = await idToken?.call();
    if (token != null) request.headers['Authorization'] = 'Bearer $token';

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      );
    } catch (_) {
      // No server, no network, or too slow.
      throw const AnalysisException(AnalysisException.unreachable);
    }
    if (response.statusCode == 401) {
      throw const AnalysisException(AnalysisException.signIn);
    }
    if (response.statusCode != 200) {
      throw const AnalysisException(AnalysisException.failed);
    }
    try {
      // The body is UTF-8 (IPA symbols such as ə); decode it explicitly.
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return AnalysisResult.fromJson(Map<String, dynamic>.from(json as Map));
    } catch (_) {
      throw const AnalysisException(AnalysisException.failed);
    }
  }
}

/// Returns canned results (same JSON as the real service) after a short delay.
class MockAnalysisService implements AnalysisService {
  @override
  Future<AnalysisResult> analyze({
    required String text,
    required String audioPath,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    return AnalysisResult.fromJson(MockData.analysisJsonFor(text));
  }
}
