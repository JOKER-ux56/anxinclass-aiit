import 'package:flutter_test/flutter_test.dart';

import 'package:anxinclass/core/security/cas_des_cipher.dart';

void main() {
  group('CasDesCipher (Guapo DES strEnc)', () {
    const vectors = <String, String>{
      'abc': 'B1F0F96F6236325F',
      '1234': '91EA70186295EC2D',
      '123456': '91EA70186295EC2D7544128D365B5FAF',
      'Abc@2026!': '73205483F6FC6227A78224935549E25DD2CA90472E2191EF',
      'a1b2c3d4e5': 'B3E15B49F586B4C4CDDAB3A529AC7874878575E03FE37A40',
    };

    for (final entry in vectors.entries) {
      test('matches portal reference for ${entry.key}', () {
        expect(CasDesCipher.encryptPortalPassword(entry.key), entry.value);
      });
    }

    test('empty password stays empty', () {
      expect(CasDesCipher.encryptPortalPassword(''), '');
    });

    test('uses the portal key chain in order', () {
      expect(
        CasDesCipher.strEnc('abc', 'itmp', 'des', 'encrypt'),
        'B1F0F96F6236325F',
      );
    });
  });
}
