import 'dart:async';
import 'dart:convert';

import 'package:llm_dart_transport/llm_dart_transport.dart';

import 'llm_transport.dart';
import 'models.dart';
import 'provider_validation.dart';
import 'validation.dart';

/// Lists the models a Translation Provider offers for one endpoint and key.
///
/// Outcomes carry no key, URL, or response text, so they are safe to show and
/// log.
final class ProviderModelCatalog {
  /// Reads `GET {apiBaseUri}/models` from an OpenAI-compatible service. A blank
  /// [apiKey] sends no `Authorization` header.
  factory ProviderModelCatalog.openAICompatible({
    required Uri apiBaseUri,
    String? apiKey,
  }) {
    final key = apiKey?.trim() ?? '';
    return ProviderModelCatalog._(
      baseUrl: validateApiBaseUri(apiBaseUri),
      headers: {if (key.isNotEmpty) 'authorization': 'Bearer $key'},
      anthropic: false,
    );
  }

  /// Reads every page of Anthropic's native Models API.
  factory ProviderModelCatalog.anthropic({
    required String apiKey,
    Uri? apiBaseUri,
    String anthropicVersion = '2023-06-01',
  }) {
    requireNonBlank(apiKey, 'apiKey');
    requireNonBlank(anthropicVersion, 'anthropicVersion');
    return ProviderModelCatalog._(
      baseUrl: validateApiBaseUri(
        apiBaseUri ?? Uri.parse('https://api.anthropic.com/v1'),
      ),
      headers: {
        'x-api-key': apiKey.trim(),
        'anthropic-version': anthropicVersion,
      },
      anthropic: true,
    );
  }

  ProviderModelCatalog._({
    required String baseUrl,
    required Map<String, String> headers,
    required bool anthropic,
  }) : _modelsUri = Uri.parse('$baseUrl/models'),
       _headers = {'accept': 'application/json', ...headers},
       _anthropic = anthropic;

  static const _pageSize = 1000;
  static const _maximumPages = 10;

  final Uri _modelsUri;
  final Map<String, String> _headers;
  final bool _anthropic;

  /// Requests the list once, giving up after [timeout] overall.
  Future<ProviderModelListOutcome> list({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final cancellation = TransportCancellation();
    try {
      return await _list(timeout, cancellation).timeout(timeout);
    } on TimeoutException {
      cancellation.cancel();
      return const ProviderModelListFailure(TranslationFailureCode.timedOut);
    } on TransportHttpException catch (error) {
      return _outcomeForStatus(error.statusCode);
    } on TransportTimeoutException {
      return const ProviderModelListFailure(TranslationFailureCode.timedOut);
    } on TransportNetworkException {
      return const ProviderModelListFailure(
        TranslationFailureCode.networkUnavailable,
      );
    } on FormatException {
      // A reachable service that answers with something else, such as a web
      // page, does not offer a model list here.
      return const ProviderModelListUnsupported();
    } on Object {
      return const ProviderModelListFailure(TranslationFailureCode.unknown);
    }
  }

  Future<ProviderModelListOutcome> _list(
    Duration timeout,
    TransportCancellation cancellation,
  ) async {
    // A followed redirect would hand `x-api-key` to whichever host it names.
    final transport = createTranslationTransport(followRedirects: false);
    final models = <String>{};
    String? after;
    for (var page = 0; page < _maximumPages; page += 1) {
      final response = await transport.send(
        TransportRequest(
          uri:
              _anthropic
                  ? _modelsUri.replace(
                    queryParameters: {
                      'limit': '$_pageSize',
                      if (after != null) 'after_id': after,
                    },
                  )
                  : _modelsUri,
          method: TransportMethod.get,
          headers: _headers,
          timeout: timeout,
          cancellation: cancellation,
          // Decoded here: Dio reports malformed JSON as a network failure.
          responseType: TransportResponseType.bytes,
        ),
      );
      final bytes = response.body;
      final body = jsonDecode(
        utf8.decode(bytes is List<int> ? bytes : const []),
      );
      models.addAll(_modelIdentifiers(body));
      if (!_anthropic || body is! Map || body['has_more'] != true) break;
      final last = body['last_id'];
      if (last is! String || last.isEmpty || last == after) break;
      after = last;
    }
    // Compatible services return no useful order; Anthropic lists the newest
    // models first.
    final identifiers = models.toList();
    if (!_anthropic) {
      identifiers.sort((a, b) {
        final byName = a.toLowerCase().compareTo(b.toLowerCase());
        return byName != 0 ? byName : a.compareTo(b);
      });
    }
    return ProviderModelList(identifiers);
  }
}

/// How one request for a Provider's models ended.
sealed class ProviderModelListOutcome {
  const ProviderModelListOutcome();
}

/// The model identifiers the Provider offers, without blanks or duplicates.
final class ProviderModelList extends ProviderModelListOutcome {
  /// Creates a list outcome.
  ProviderModelList(Iterable<String> modelIdentifiers)
    : modelIdentifiers = List.unmodifiable(modelIdentifiers);

  /// Identifiers accepted by the Provider's translation endpoint. The Provider
  /// does not say which of them generate text.
  final List<String> modelIdentifiers;
}

/// The service answered but does not offer a model list at this endpoint.
final class ProviderModelListUnsupported extends ProviderModelListOutcome {
  /// Creates an unsupported outcome.
  const ProviderModelListUnsupported();
}

/// The list could not be read.
final class ProviderModelListFailure extends ProviderModelListOutcome {
  /// Creates a failure outcome.
  const ProviderModelListFailure(this.code);

  /// The stable failure category.
  final TranslationFailureCode code;
}

ProviderModelListOutcome _outcomeForStatus(int status) => switch (status) {
  404 || 405 || 501 => const ProviderModelListUnsupported(),
  401 => const ProviderModelListFailure(
    TranslationFailureCode.authenticationFailed,
  ),
  403 => const ProviderModelListFailure(TranslationFailureCode.accessDenied),
  429 => const ProviderModelListFailure(TranslationFailureCode.rateLimited),
  >= 500 => const ProviderModelListFailure(
    TranslationFailureCode.providerUnavailable,
  ),
  _ => const ProviderModelListFailure(TranslationFailureCode.requestRejected),
};

/// Reads `{"data": [{"id": …}]}`, or the bare array some services return.
Iterable<String> _modelIdentifiers(Object? body) {
  final entries = body is Map ? body['data'] : body;
  if (entries is! List) throw const FormatException('Not a model list.');
  return [
    for (final entry in entries)
      if (entry is Map)
        if (entry['id'] case final String id when id.trim().isNotEmpty)
          id.trim(),
  ];
}
