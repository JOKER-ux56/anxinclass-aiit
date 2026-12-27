import 'dart:typed_data';

import 'package:pointycastle/export.dart' show DESedeEngine, KeyParameter;

/// 安小信门户登录页使用的 Guapo DES `strEnc(data, firstKey, secondKey, thirdKey)`。
///
/// 门户的 `uaac-server/js/zhxy/des.js` 与标准 DES 只有 PC-1 密钥置换不同：
/// Guapo 按 `i=0..6, k=7..0` 取 `8*k+i`。这里先把它的每一块 64-bit 密钥
/// 重排成标准 DES 密钥，再用 K1=K2=K3 的三重 DES 引擎执行单 DES 加密。
class CasDesCipher {
  const CasDesCipher._();

  static const _hex = '0123456789ABCDEF';

  /// 标准 FIPS 46-3 DES 的 PC-1，0-based 位索引。
  static const _stdPc1 = <int>[
    56,
    48,
    40,
    32,
    24,
    16,
    8,
    0,
    57,
    49,
    41,
    33,
    25,
    17,
    9,
    1,
    58,
    50,
    42,
    34,
    26,
    18,
    10,
    2,
    59,
    51,
    43,
    35,
    62,
    54,
    46,
    38,
    30,
    22,
    14,
    6,
    61,
    53,
    45,
    37,
    29,
    21,
    13,
    5,
    60,
    52,
    44,
    36,
    28,
    20,
    12,
    4,
    27,
    19,
    11,
    3,
  ];

  /// 与安小信门户登录页 `strEnc(password, 'itmp', 'des', 'encrypt')` 一致。
  static String encryptPortalPassword(String password) =>
      strEnc(password, 'itmp', 'des', 'encrypt');

  static String strEnc(
    String data,
    String firstKey, [
    String secondKey = '',
    String thirdKey = '',
  ]) {
    if (data.isEmpty) return '';
    final keyChain = <Uint8List>[
      for (final key in [firstKey, secondKey, thirdKey])
        if (key.isNotEmpty)
          for (final block in _toBlocks(key)) _adaptKeyForStandardDes(block),
    ];
    final out = StringBuffer();
    for (final block in _toBlocks(data)) {
      var current = block;
      for (final key in keyChain) {
        current = _desEncryptBlock(current, key);
      }
      for (final byte in current) {
        out
          ..write(_hex[(byte >> 4) & 0x0f])
          ..write(_hex[byte & 0x0f]);
      }
    }
    return out.toString();
  }

  static Uint8List _adaptKeyForStandardDes(Uint8List guapoKey) {
    final adapted = Uint8List(8);
    for (var pos = 0; pos < 56; pos++) {
      final i = pos ~/ 8;
      final j = pos % 8;
      final k = 7 - j;
      final srcBit = 8 * k + i;
      final dstBit = _stdPc1[pos];
      final bit = (guapoKey[srcBit ~/ 8] >> (7 - (srcBit % 8))) & 1;
      if (bit != 0) {
        adapted[dstBit ~/ 8] |= 1 << (7 - (dstBit % 8));
      }
    }
    return adapted;
  }

  /// 门户 des.js 按每 4 个 UTF-16 code unit 组成一个 64-bit 块（高字节在前）。
  static List<Uint8List> _toBlocks(String text) {
    final result = <Uint8List>[];
    for (var offset = 0; offset < text.length; offset += 4) {
      final block = Uint8List(8);
      for (var i = 0; i < 4; i++) {
        final idx = offset + i;
        if (idx < text.length) {
          final code = text.codeUnitAt(idx);
          block[i * 2] = (code >> 8) & 0xff;
          block[i * 2 + 1] = code & 0xff;
        }
      }
      result.add(block);
    }
    return result;
  }

  static Uint8List _desEncryptBlock(Uint8List block, Uint8List key) {
    final engine = DESedeEngine()
      ..init(true, KeyParameter(Uint8List.fromList([...key, ...key, ...key])));
    final out = Uint8List(8);
    engine.processBlock(block, 0, out, 0);
    return out;
  }
}
