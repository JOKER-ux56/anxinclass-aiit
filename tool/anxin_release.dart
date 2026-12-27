// Builds the two update assets consumed by the Android updater:
//   newclass.apk   — universal, release-signed APK
//   version.json   — version, size, SHA-256, notes and release history
//
// Run from the repository root after `flutter build apk --release`.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const _assetName = 'newclass.apk';

Never _fail(String message) {
  stderr.writeln('anxin_release: $message');
  exit(2);
}

String _join(String a, String b) =>
    '$a${Platform.pathSeparator}${b.replaceAll('/', Platform.pathSeparator)}';

Map<String, String> _parseOptions(List<String> arguments) {
  const allowed = {'apk', 'output'};
  final options = <String, String>{};
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    if (!argument.startsWith('--')) {
      _fail('unexpected argument: $argument');
    }
    final name = argument.substring(2);
    if (!allowed.contains(name)) _fail('unknown option: --$name');
    if (i + 1 >= arguments.length || arguments[i + 1].startsWith('--')) {
      _fail('--$name requires a value');
    }
    options[name] = arguments[++i];
  }
  return options;
}

/// Reads `version: 1.2.3+45` from pubspec.yaml. The build number is the
/// Android versionCode and must strictly increase for every release.
({String name, int code}) _readVersion(String pubspec) {
  final file = File(pubspec);
  if (!file.existsSync()) _fail('pubspec.yaml not found at $pubspec');
  final match = RegExp(
    r'^version:[ \t]+([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\+([0-9]+)[ \t]*$',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  if (match == null) _fail('pubspec version must look like 1.2.3+45');
  final code = int.tryParse(match.group(2)!);
  if (code == null || code <= 0 || code > 2147483647) {
    _fail('pubspec build number is outside the Android versionCode range');
  }
  return (name: match.group(1)!, code: code);
}

/// Keeps the same changelog shape used by the upstream history parser.
List<Map<String, String>> _readHistory(String changelog, String version) {
  final file = File(changelog);
  if (!file.existsSync()) _fail('CHANGELOG.md not found at $changelog');
  final text = file.readAsStringSync();
  final heading = RegExp(
    r'^##[ \t]+\[?([0-9]+\.[0-9]+\.[0-9]+)\]?(?:[ \t]+-[ \t]+.*)?[ \t]*$',
    multiLine: true,
  );
  final matches = heading.allMatches(text).toList();
  final history = <Map<String, String>>[];
  String? currentNotes;
  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
    final notes = text.substring(match.end, end).trim();
    if (notes.isEmpty) continue;
    final name = match.group(1)!;
    history.add({'versionName': name, 'notes': notes});
    if (name == version) currentNotes = notes;
  }
  if (currentNotes == null) {
    _fail('CHANGELOG.md has no release notes for version $version');
  }
  return history;
}

String _utcTimestamp(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}-${two(value.month)}-'
      '${two(value.day)}T${two(value.hour)}:${two(value.minute)}:'
      '${two(value.second)}Z';
}

Future<void> main(List<String> arguments) async {
  final options = _parseOptions(arguments);
  final root = Directory.current.path;
  final apkPath = options['apk'];
  if (apkPath == null || apkPath.trim().isEmpty) {
    _fail(
      'usage: dart run tool/anxin_release.dart --apk <path> '
      '[--output build/release]',
    );
  }
  final source = File(apkPath);
  if (!source.existsSync()) _fail('release APK not found: $apkPath');

  final version = _readVersion(_join(root, 'pubspec.yaml'));
  final history = _readHistory(_join(root, 'CHANGELOG.md'), version.name);
  final notes = history.firstWhere(
    (entry) => entry['versionName'] == version.name,
  )['notes']!;

  final output = Directory(options['output'] ?? 'build/release');
  await output.create(recursive: true);
  final apk = File(_join(output.path, _assetName));
  if (source.absolute.path == apk.absolute.path) {
    _fail('source and destination APK must be different files');
  }
  await source.copy(apk.path);

  final size = await apk.length();
  if (size <= 0) _fail('release APK is empty');
  final digest = sha256.convert(await apk.readAsBytes()).toString();
  final metadata = <String, Object>{
    'versionName': version.name,
    'versionCode': version.code,
    'apk': _assetName,
    'sha256': digest,
    'size': size,
    'publishedAt': _utcTimestamp(DateTime.now().toUtc()),
    'notes': notes,
    'history': history,
  };

  await File(_join(output.path, 'version.json')).writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(metadata)}\n',
    encoding: utf8,
  );
  await File(_join(output.path, 'SHA256SUMS.txt'))
      .writeAsString('$digest  $_assetName\n', encoding: ascii);
  await File(_join(output.path, 'release-notes.txt'))
      .writeAsString('$notes\n', encoding: utf8);

  stdout.writeln(
    'Prepared ${version.name} (${version.code}) in ${output.path}',
  );
  stdout.writeln('APK size: $size bytes');
  stdout.writeln('SHA-256: $digest');
}
