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
                'kind': gatewayJobTools.contains(name) ? 'job' : 'instant',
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
      case ('POST', ['v0', 'gateway', 'uploads']):
        gatewayUploads.add(request.bodyBytes);
        return _json({
          'uploadId': 'upload_00000000-0000-4000-8000-000000000001',
        }, 201);
      case ('GET', ['v0', 'gateway', 'jobs', final id]):
        final job = gatewayJobs[id];
        return job == null
            ? _json({'error': 'jobNotFound'}, 404)
            : _json(job());
      case ('GET', ['v0', 'gateway', 'files', final token]):
        final output = gatewayFiles[token];
        return output == null
            ? _json({'error': 'notFound'}, 404)
            : http.Response.bytes(
                output.bytes,
                200,
                headers: {
                  'content-type': output.contentType,
                  'content-length': '${output.bytes.length}',
                },
              );
      default:
        return _json({'error': 'notFound'}, 404);
    }
  }
}
