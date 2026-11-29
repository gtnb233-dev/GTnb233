import 'dart:convert';
import 'dart:io';

const _releaseHost = 'api.github.com';
const _repository = 'gtnb233-dev/GTnb233';
final windowsLatestReleaseUri =
    Uri.https(_releaseHost, '/repos/$_repository/releases/latest');

List<int>? _versionParts(String value) {
  final match = RegExp(r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:\+[\w.-]+)?$')
      .firstMatch(value.trim());
  if (match == null) return null;
  return [
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3] ?? '0'),
  ];
}

bool isNewerWindowsRelease(String tag, String current) {
  final first = _versionParts(tag);
  final second = _versionParts(current);
  if (first == null || second == null) return false;
  for (var i = 0; i < first.length; i++) {
    if (first[i] != second[i]) return first[i] > second[i];
  }
  return false;
}

class WindowsRelease {
  const WindowsRelease(this.tag, this.notes);

  final String tag;
  final String notes;

  Uri get downloadPage =>
      Uri.https('github.com', '/$_repository/releases/tag/$tag');
}

Future<WindowsRelease> fetchWindowsRelease() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    return await (() async {
      final request = await client.getUrl(windowsLatestReleaseUri);
      request.headers
          .set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, 'Survey-GT-Windows');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('GitHub HTTP ${response.statusCode}');
      }
      final data = jsonDecode(await utf8.decoder.bind(response).join());
      if (data is! Map ||
          data['tag_name'] is! String ||
          _versionParts(data['tag_name'] as String) == null) {
        throw const FormatException('GitHub release tag');
      }
      return WindowsRelease(data['tag_name'] as String,
          data['body'] is String ? data['body'] as String : '');
    })()
        .timeout(const Duration(seconds: 9));
  } finally {
    client.close(force: true);
  }
}
