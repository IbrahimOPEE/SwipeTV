import 'package:basic_utils/basic_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pointycastle/pointycastle.dart';

class CertificateManager {
  static const String _keyPrivateKey = 'tv_private_key';
  static const String _keyCertificate = 'tv_certificate';

  static Future<Map<String, String>> getOrCreateCertificate() async {
    final prefs = await SharedPreferences.getInstance();
    String? privateKeyPem = prefs.getString(_keyPrivateKey);
    String? certificatePem = prefs.getString(_keyCertificate);

    if (privateKeyPem != null && certificatePem != null) {
      return {
        'privateKey': privateKeyPem,
        'certificate': certificatePem,
      };
    }

    // Generate new certificate
    return await _generateAndSaveCertificate();
  }

  static Future<Map<String, String>> _generateAndSaveCertificate() async {
    // Generate RSA Key Pair (2048 bit)
    final AsymmetricKeyPair keyPair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
    
    // Generate Self-Signed Certificate
    final String certificatePem = X509Utils.generateSelfSignedCertificate(
      keyPair.privateKey as RSAPrivateKey,
      'CN=SwipeTV Remote',
      365 * 10, // 10 years
    );

    // Convert Private Key to PEM
    final String privateKeyPem = CryptoUtils.encodeRSAPrivateKeyToPem(keyPair.privateKey as RSAPrivateKey);

    // Save to prefs
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPrivateKey, privateKeyPem);
    await prefs.setString(_keyCertificate, certificatePem);

    return {
      'privateKey': privateKeyPem,
      'certificate': certificatePem,
    };
  }

  static RSAPrivateKey getPrivateKeyFromPem(String pem) {
    return CryptoUtils.rsaPrivateKeyFromPem(pem);
  }

  static X509CertificateData getCertificateFromPem(String pem) {
    return X509Utils.x509CertificateFromPem(pem);
  }
}
