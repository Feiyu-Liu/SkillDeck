import 'dart:io';

final class WindowsInternetSettings {
  const WindowsInternetSettings({
    this.proxyEnabled = false,
    this.proxyServer = '',
    this.proxyOverride = '',
    this.hasAutoConfig = false,
  });

  final bool proxyEnabled;
  final String proxyServer;
  final String proxyOverride;
  final bool hasAutoConfig;
}

WindowsInternetSettings? readWindowsInternetSettings() {
  try {
    final result = Process.runSync('reg.exe', [
      'query',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
    ]);
    if (result.exitCode == 0 && result.stdout is String) {
      return parseWindowsInternetSettings(result.stdout as String);
    }
  } on ProcessException {
    // Registry settings are optional. Do not log tool output or proxy values.
  } on FormatException {
    // An undecodable registry response is also unavailable.
  }
  return null;
}

WindowsInternetSettings parseWindowsInternetSettings(String output) {
  final values = <String, String>{};
  for (final line in output.split('\n')) {
    final match = RegExp(
      r'^\s*(ProxyEnable|ProxyServer|ProxyOverride|AutoConfigURL)\s+'
      r'(REG_DWORD|REG_SZ)(?:\s+(.*))?$',
      caseSensitive: false,
    ).firstMatch(line.trimRight());
    if (match == null) continue;
    final name = match[1]!.toLowerCase();
    final type = match[2]!.toUpperCase();
    if (type == (name == 'proxyenable' ? 'REG_DWORD' : 'REG_SZ')) {
      values[name] = match[3]?.trim() ?? '';
    }
  }
  return WindowsInternetSettings(
    proxyEnabled: int.tryParse(values['proxyenable'] ?? '') == 1,
    proxyServer: values['proxyserver'] ?? '',
    proxyOverride: values['proxyoverride'] ?? '',
    hasAutoConfig: values['autoconfigurl']?.isNotEmpty ?? false,
  );
}

String resolveCloudProxy(
  Uri url, {
  required Map<String, String> environment,
  required WindowsInternetSettings? settings,
}) {
  const direct = 'DIRECT';
  final host = _dnsHost(url.host);
  final address = InternetAddress.tryParse(host);
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      address?.isLoopback == true ||
      (host.startsWith('::ffff:') &&
          InternetAddress.tryParse(host.substring(7))?.isLoopback == true)) {
    return direct;
  }
  final noProxy = environment['NO_PROXY'] ?? environment['no_proxy'] ?? '';
  for (final entry in noProxy.split(',')) {
    final pattern = _dnsHost(entry.trim()).replaceFirst(RegExp(r'^\.'), '');
    if (pattern == '*' ||
        (pattern.isNotEmpty &&
            (host == pattern || host.endsWith('.$pattern')))) {
      return direct;
    }
  }
  if (_proxyDirective(environment['HTTPS_PROXY']) ??
          _proxyDirective(environment['https_proxy'])
      case final proxy?) {
    return proxy;
  }
  if (settings == null || settings.hasAutoConfig || !settings.proxyEnabled) {
    return direct;
  }
  for (final entry in settings.proxyOverride.split(';')) {
    final pattern = entry.trim().toLowerCase();
    if (pattern == '<local>') {
      if (address == null && !host.contains('.')) return direct;
    } else if (pattern.isNotEmpty) {
      final wildcard = RegExp.escape(pattern).replaceAll(r'\*', '.*');
      if (RegExp('^$wildcard\$').hasMatch(host)) return direct;
    }
  }
  final server = settings.proxyServer;
  if (!server.contains('=')) return _proxyDirective(server) ?? direct;
  for (final entry in server.split(';')) {
    final separator = entry.indexOf('=');
    if (separator == -1) continue;
    if (entry.substring(0, separator).trim().toLowerCase() == url.scheme) {
      return _proxyDirective(entry.substring(separator + 1)) ?? direct;
    }
  }
  return direct;
}

String _dnsHost(String host) =>
    host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');

String? _proxyDirective(String? value) {
  final proxy = value?.trim();
  if (proxy == null || proxy.isEmpty) return null;
  final uri = Uri.tryParse(proxy.contains('://') ? proxy : 'http://$proxy');
  if (uri == null || !uri.hasAuthority) return null;
  final host = uri.host;
  final address = InternetAddress.tryParse(host);
  final endpoint = address?.type == InternetAddressType.IPv6 ? '[$host]' : host;
  if (address?.type != InternetAddressType.IPv6 &&
      !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(host)) {
    return null;
  }
  // IOClient's proxy callback accepts an address only.
  final port = uri.hasPort ? uri.port : 80;
  if (port < 1 || port > 65535) return null;
  return 'PROXY $endpoint:$port';
}
