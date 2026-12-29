String? buildOfficialAppLoginUri(String? url) {
  if (url == null || url.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(url);
  if (uri == null) {
    return null;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    return null;
  }
  if (uri.host.isEmpty) {
    return null;
  }
  return 'bilibili://browser?url=${Uri.encodeComponent(url)}';
}
