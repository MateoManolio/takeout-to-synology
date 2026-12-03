import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Error de red/serialización al hablar con DSM.
class SynologyTransportException implements Exception {
  final String message;

  const SynologyTransportException(this.message);

  @override
  String toString() => message;
}

/// Capa HTTP inyectable: los tests usan un fake y la app usa [HttpSynologyTransport].
abstract class SynologyTransport {
  Future<Map<String, dynamic>> post(
    Uri uri,
    Map<String, String> body, {
    Map<String, String> headers = const {},
  });

  void close();
}

/// Transporte real contra DSM (`auth.cgi` / `entry.cgi`).
class HttpSynologyTransport implements SynologyTransport {
  final HttpClient _client;

  HttpSynologyTransport({
    bool verifyTls = true,
    Duration connectionTimeout = const Duration(seconds: 15),
  }) : _client = HttpClient() {
    if (!verifyTls) {
      _client.badCertificateCallback = (cert, host, port) => true;
    }
    _client.connectionTimeout = connectionTimeout;
  }

  @override
  Future<Map<String, dynamic>> post(
    Uri uri,
    Map<String, String> body, {
    Map<String, String> headers = const {},
  }) async {
    try {
      final request = await _client.postUrl(uri);
      headers.forEach(request.headers.set);
      request.headers.contentType =
          ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      request.write(_encodeForm(body));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        throw SynologyTransportException('HTTP ${response.statusCode} en $uri');
      }
      try {
        final decoded = jsonDecode(text);
        if (decoded is! Map<String, dynamic>) {
          throw SynologyTransportException('Respuesta no JSON de $uri');
        }
        return decoded;
      } on FormatException {
        throw SynologyTransportException('JSON inválido de $uri');
      }
    } on SocketException catch (error) {
      throw SynologyTransportException('No se pudo conectar a $uri: '
          '${error.message}');
    } on HandshakeException catch (error) {
      throw SynologyTransportException('TLS inválido en $uri: ${error.message} '
          '(¿certificado self-signed? probá verify_tls = false)');
    } on HttpException catch (error) {
      throw SynologyTransportException('HTTP error en $uri: ${error.message}');
    }
  }

  @override
  void close() => _client.close(force: true);
}

String _encodeForm(Map<String, String> body) => body.entries
    .map((entry) => '${Uri.encodeQueryComponent(entry.key)}='
        '${Uri.encodeQueryComponent(entry.value)}')
    .join('&');
