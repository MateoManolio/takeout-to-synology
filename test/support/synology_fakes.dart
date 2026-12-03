import 'package:takeout_to_synology/src/synology/transport.dart';

typedef FakeHandler = Future<Map<String, dynamic>> Function(
  Uri uri,
  Map<String, String> body,
  Map<String, String> headers,
);

class CallRecord {
  final Uri uri;
  final Map<String, String> body;
  final Map<String, String> headers;

  const CallRecord({
    required this.uri,
    required this.body,
    required this.headers,
  });
}

/// Transporte falso para tests: registra llamadas y delega en un handler.
class FakeTransport implements SynologyTransport {
  final FakeHandler handler;
  final List<CallRecord> calls = [];
  bool closed = false;

  FakeTransport(this.handler);

  @override
  Future<Map<String, dynamic>> post(
    Uri uri,
    Map<String, String> body, {
    Map<String, String> headers = const {},
  }) {
    calls.add(CallRecord(uri: uri, body: body, headers: headers));
    return handler(uri, body, headers);
  }

  @override
  void close() {
    closed = true;
  }
}

/// Respuesta de login exitoso.
Map<String, dynamic> loginSuccess({String sid = 'SID'}) => {
      'success': true,
      'data': {'sid': sid},
    };

bool isAuthCall(Uri uri) => uri.path.endsWith('auth.cgi');
