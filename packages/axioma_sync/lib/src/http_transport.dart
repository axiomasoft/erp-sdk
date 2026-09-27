import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_sync/src/protocol.dart';

/// Actual native HTTP transport. The host owns endpoint enrollment, credential
/// rotation and its agreed acknowledgment wire decoder; no domain/auth context
/// can be created from the response. Browser hosts inject another
/// SyncTransport.
final class HttpSyncTransport extends SyncTransport {
  /// Credentials may never follow a redirect or leave the enrolled HTTPS
  /// origin.
  HttpSyncTransport({
    required this.endpoint,
    required this.client,
    required this.credentials,
    required this.decodeAck,
    this.timeout = const Duration(seconds: 10),
    this.loopbackTest = false,
  }) {
    if (endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty ||
        (endpoint.scheme != 'https' &&
            !(loopbackTest &&
                endpoint.scheme == 'http' &&
                {'localhost', '127.0.0.1', '::1'}.contains(endpoint.host))) ||
        timeout <= Duration.zero) {
      throw ArgumentError('Enrolled HTTPS sync endpoint required');
    }
  }

  /// Host-enrolled endpoint; never inferred from incoming data or a redirect.
  final Uri endpoint;

  /// Shared host lifecycle-owned client.
  final HttpClient client;

  /// Fresh per-request host credentials, never persisted in the queue.
  final Future<String> Function() credentials;

  /// Agreed peer wire profile to the immutable H9 acknowledgment surface.
  final SyncAck Function(Map<String, Object?>) decodeAck;

  /// Whole HTTP operation deadline.
  final Duration timeout;

  /// Explicitly permits HTTP only on loopback for integration tests.
  final bool loopbackTest;

  @override
  Future<bool> probe() async {
    try {
      final response = await _request('HEAD');
      return response.$1 == HttpStatus.ok ||
          response.$1 == HttpStatus.noContent;
    } on Object {
      return false;
    }
  }

  @override
  Future<SyncAck> sendBatch(SyncEnvelope envelope) async {
    final response = await _request('POST', body: envelope.encode());
    if (response.$1 == HttpStatus.unauthorized ||
        response.$1 == HttpStatus.forbidden) {
      throw const SyncProtocolRejected(
        'peer_credentials_denied',
        retriable: false,
      );
    }
    if (response.$1 != HttpStatus.ok) {
      throw const SyncProtocolRejected('peer_unavailable', retriable: true);
    }
    try {
      return decodeAck(
        Map<String, Object?>.from(jsonDecode(response.$2) as Map),
      );
    } on Object {
      throw const SyncProtocolRejected('ack_malformed', retriable: true);
    }
  }

  Future<(int, String)> _request(String method, {String? body}) async {
    final watch = Stopwatch()..start();
    HttpClientRequest? pending;
    Future<T> bounded<T>(Future<T> operation) {
      final remaining = timeout - watch.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Sync HTTP deadline');
      }
      return operation.timeout(remaining);
    }

    try {
      final token = await bounded(credentials());
      if (token.isEmpty) {
        throw const SyncProtocolRejected(
          'credentials_missing',
          retriable: false,
        );
      }
      var abandoned = false;
      final opening = client.openUrl(method, endpoint).then((request) {
        if (abandoned) request.abort();
        return request;
      });
      try {
        pending = await bounded(opening);
      } on Object {
        abandoned = true;
        rethrow;
      }
      final request = pending!
        ..followRedirects = false
        ..headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final bytes = utf8.encode(body);
        if (bytes.length > 4194304) {
          throw const SyncProtocolRejected('batch_too_large', retriable: false);
        }
        request
          ..headers.contentType = ContentType.json
          ..contentLength = bytes.length
          ..add(bytes);
      }
      final response = await bounded(request.close());
      if (response.contentLength > 65536) {
        throw const SyncProtocolRejected('ack_too_large', retriable: true);
      }
      final bytes = await bounded(() async {
        final result = <int>[];
        await for (final chunk in response) {
          if (result.length + chunk.length > 65536) {
            throw const SyncProtocolRejected('ack_too_large', retriable: true);
          }
          result.addAll(chunk);
        }
        return result;
      }());
      return (response.statusCode, utf8.decode(bytes));
    } on Object {
      pending?.abort();
      rethrow;
    }
  }
}
