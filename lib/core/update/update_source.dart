/// Where release metadata and the signed APK are published.
///
/// The format is deliberately limited to a GitHub `owner/repo` pair: the
/// downloader only talks to GitHub and never sends update traffic to an
/// arbitrary host typed by the user.
class UpdateSource {
  const UpdateSource(this.repository);

  final String repository;

  /// Set at build time with
  /// `--dart-define=ANXIN_UPDATE_REPOSITORY=owner/repo`.
  static const builtInRepository = String.fromEnvironment(
    'ANXIN_UPDATE_REPOSITORY',
  );

  static const _ownerPattern = r'[A-Za-z0-9][A-Za-z0-9-]{0,38}';
  static const _repositoryPattern = r'[A-Za-z0-9][A-Za-z0-9._-]{0,99}';

  static bool isValidRepository(String value) {
    final trimmed = value.trim();
    if (trimmed.contains('..')) return false;
    return RegExp('^$_ownerPattern/$_repositoryPattern\$').hasMatch(trimmed);
  }

  static UpdateSource? get builtIn {
    final value = builtInRepository.trim();
    return isValidRepository(value) ? UpdateSource(value) : null;
  }

  static UpdateSource? tryParse(String? value) {
    final trimmed = value?.trim() ?? '';
    return isValidRepository(trimmed) ? UpdateSource(trimmed) : null;
  }

  /// GitHub's latest-release permalink. Each publish creates its own version
  /// tag, so resolving this path never replaces an older release's assets.
  Uri _latestAsset(String name) =>
      Uri.https('github.com', '/$repository/releases/latest/download/$name');

  Uri get metadataUri => _latestAsset('version.json');

  Uri apkUri(String apk) {
    if (apk != 'newclass.apk') {
      throw ArgumentError.value(apk, 'apk', 'Unsupported release asset');
    }
    return _latestAsset(apk);
  }
}
