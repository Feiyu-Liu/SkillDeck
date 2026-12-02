part of 'fake_cloud_service.dart';

extension _GatewayRoute on FakeCloudService {
  http.Response _gateway(http.Request request) {
    switch ((request.method, request.url.pathSegments)) {
      case ('GET', ['v0', 'gateway', 'tools']):
        return _json({
          'tools': [
            for (final name in gatewayTools.keys)
              {
                'name': name,
                'kind': 'instant',
                'description':
                    'Echo a fixture message. Costs 1 credit per call.',
                'inputSchema': {'type': 'object'},
                'priceRule': {'kind': 'fixed', 'credits': 1},
              },
          ],
        });
      case ('POST', ['v0', 'gateway', 'tools', final name, final action])
          when action == 'quote' || action == 'call':
        final tool = gatewayTools[name];
        if (tool == null) return _json({'error': 'notFound'}, 404);
        final input = jsonDecode(request.body);
        if (input is! Map<String, Object?>) {
          return _json({'error': 'invalidInput'}, 400);
        }
        final (status, response) = tool(action, input);
        return _json(response, status);
      default:
        return _json({'error': 'notFound'}, 404);
    }
  }
}
