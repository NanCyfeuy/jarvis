/// Whether what is sent to the server at [url] can be read on the way: it has no
/// encryption and is not on this device, a home network or a private network
/// such as Tailscale, which encrypts by itself.
bool isExposedServer(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null &&
      uri.scheme == 'http' &&
      uri.host.isNotEmpty &&
      !_isPrivateHost(uri.host.toLowerCase());
}

const _privateNames = [
  '.local',
  '.localhost',
  '.lan',
  '.home',
  '.internal',
  '.home.arpa',
  '.ts.net',
];

bool _isPrivateHost(String host) {
  if (host.contains(':')) {
    // IPv6: this device, link-local and unique local addresses.
    return host == '::1' || RegExp(r'^(fe[89ab]|f[cd])[0-9a-f]').hasMatch(host);
  }
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length == 4 && !parts.contains(null)) {
    final [first, second, _, _] = parts.cast<int>();
    return first == 10 ||
        first == 127 ||
        (first == 172 && second >= 16 && second < 32) ||
        (first == 192 && second == 168) ||
        (first == 169 && second == 254) ||
        (first == 100 && second >= 64 && second < 128);
  }
  // A single word is a name of the home network, but a number is an address.
  return (parts.length == 1 && RegExp('[a-z]').hasMatch(host)) &&
          !host.startsWith('0x') ||
      _privateNames.any(host.endsWith);
}
