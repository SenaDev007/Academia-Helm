import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// ═══════════════════════════════════════════════════════════════════════════
// HELM CONNECT — E2EE RSA-OAEP 2048 / SHA-256 (miroir exact de
// apps/web-app/src/lib/chat/crypto.ts).
//
// Le web génère la paire de clés dans le NAVIGATEUR (WebCrypto, IndexedDB) et
// publie la clé publique sur POST /chat/keys. Les messages texte (< 400
// caractères) des conversations DIRECTES sont chiffrés pour le destinataire :
// `E2E:<base64 RSA-OAEP>`.
//
// Ce module apporte la PARITÉ MOBILE en pur Dart (BigInt + package crypto,
// AUCUNE dépendance ajoutée) :
//   • génération de paire RSA-2048 (Miller-Rabin, exposant 65537) ;
//   • export/import SPKI DER base64 — interopérable WebCrypto (validé par
//     tests croisés : SPKI mobile accepté par importKey('spki') du navigateur,
//     cryptogrammes WebCrypto déchiffrés ici et inversement) ;
//   • OAEP (RFC 8017) avec SHA-256 + MGF1-SHA256 et label vide — identique à
//     crypto.subtle.encrypt({name:'RSA-OAEP'}, …, hash SHA-256) ;
//   • clé privée stockée dans flutter_secure_storage (Keychain/Keystore) —
//     l'équivalent natif de l'IndexedDB du web ;
//   • déchiffrement par lots dans un isolate (l'UI ne fige jamais).
//
// Comportements volontairement identiques au web (crypto.ts) :
//   • message > 190 octets (limite OAEP-2048) → renvoyé EN CLAIR (le web
//     catch l'échec de subtle.encrypt et retombe sur le clair) ;
//   • échec de déchiffrement → « 🔒 Message chiffré (déchiffrement
//     impossible) » / « (clé privée manquante) ».
// ═══════════════════════════════════════════════════════════════════════════

class ConnectPrivateKey {
  const ConnectPrivateKey({
    required this.n,
    required this.e,
    required this.d,
    required this.p,
    required this.q,
    required this.dp,
    required this.dq,
    required this.qi,
  });

  final BigInt n, e, d, p, q, dp, dq, qi;

  Map<String, String> toJson() => <String, String>{
        'n': n.toRadixString(16),
        'e': e.toRadixString(16),
        'd': d.toRadixString(16),
        'p': p.toRadixString(16),
        'q': q.toRadixString(16),
        'dp': dp.toRadixString(16),
        'dq': dq.toRadixString(16),
        'qi': qi.toRadixString(16),
      };

  static ConnectPrivateKey? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(raw);
    final List<String> fields = <String>['n', 'e', 'd', 'p', 'q', 'dp', 'dq', 'qi'];
    for (final String f in fields) {
      if (m[f] is! String || (m[f] as String).isEmpty) return null;
    }
    try {
      return ConnectPrivateKey(
        n: _hex(m['n']!), e: _hex(m['e']!), d: _hex(m['d']!),
        p: _hex(m['p']!), q: _hex(m['q']!),
        dp: _hex(m['dp']!), dq: _hex(m['dq']!), qi: _hex(m['qi']!),
      );
    } catch (_) {
      return null;
    }
  }

  static BigInt _hex(String s) => BigInt.parse(s, radix: 16);
}

// ─── Octets / hexadécimal / base64 ───────────────────────────────────────────

Uint8List _randomBytes(int n) {
  final Random rnd = Random.secure();
  final Uint8List out = Uint8List(n);
  for (int i = 0; i < n; i++) {
    out[i] = rnd.nextInt(256);
  }
  return out;
}

Uint8List _sha256(Uint8List data) => Uint8List.fromList(sha256.convert(data).bytes);

BigInt _os2ip(Uint8List b) => BigInt.parse(_bytesToHex(b), radix: 16);

Uint8List _i2osp(BigInt x, int len) {
  String h = x.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  if (h.length >> 1 > len) throw const FormatException('entier trop grand');
  final Uint8List b = _hexToBytes(h);
  final Uint8List out = Uint8List(len);
  out.setRange(len - b.length, len, b);
  return out;
}

String _bytesToHex(Uint8List b) {
  final StringBuffer sb = StringBuffer();
  for (final int byte in b) {
    sb.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List _hexToBytes(String h) {
  if (h.length.isOdd) h = '0$h';
  final Uint8List out = Uint8List(h.length >> 1);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

// ─── MGF1-SHA256 + OAEP (RFC 8017, label vide) ───────────────────────────────

Uint8List _mgf1(Uint8List seed, int length) {
  final BytesBuilder out = BytesBuilder(copy: false);
  int counter = 0;
  while (out.length < length) {
    final Uint8List c = Uint8List(4);
    c[0] = (counter >> 24) & 0xff;
    c[1] = (counter >> 16) & 0xff;
    c[2] = (counter >> 8) & 0xff;
    c[3] = counter & 0xff;
    out.add(_sha256(Uint8List.fromList(<int>[...seed, ...c])));
    counter++;
  }
  return Uint8List.sublistView(out.takeBytes(), 0, length);
}

Uint8List _oaepEncode(Uint8List msg, int k) {
  const int hLen = 32;
  final int mLen = msg.length;
  if (mLen > k - 2 * hLen - 2) throw const FormatException('message trop long');
  final Uint8List lHash = _sha256(Uint8List(0));
  final Uint8List ps = Uint8List(k - mLen - 2 * hLen - 2);
  final Uint8List db = Uint8List.fromList(
      <int>[...lHash, ...ps, 0x01, ...msg]);
  final Uint8List seed = _randomBytes(hLen);
  final Uint8List dbMask = _mgf1(seed, k - hLen - 1);
  final Uint8List maskedDB = Uint8List(db.length);
  for (int i = 0; i < db.length; i++) {
    maskedDB[i] = db[i] ^ dbMask[i];
  }
  final Uint8List seedMask = _mgf1(maskedDB, hLen);
  final Uint8List maskedSeed = Uint8List(hLen);
  for (int i = 0; i < hLen; i++) {
    maskedSeed[i] = seed[i] ^ seedMask[i];
  }
  return Uint8List.fromList(<int>[0x00, ...maskedSeed, ...maskedDB]);
}

Uint8List _oaepDecode(Uint8List em, int k) {
  const int hLen = 32;
  if (em.length != k || k < 2 * hLen + 2) {
    throw const FormatException('erreur de déchiffrement');
  }
  final int y = em[0];
  final Uint8List maskedSeed = Uint8List.sublistView(em, 1, 1 + hLen);
  final Uint8List maskedDB = Uint8List.sublistView(em, 1 + hLen);
  final Uint8List seedMask = _mgf1(maskedDB, hLen);
  final Uint8List seed = Uint8List(hLen);
  for (int i = 0; i < hLen; i++) {
    seed[i] = maskedSeed[i] ^ seedMask[i];
  }
  final Uint8List dbMask = _mgf1(seed, k - hLen - 1);
  final Uint8List db = Uint8List(maskedDB.length);
  for (int i = 0; i < maskedDB.length; i++) {
    db[i] = maskedDB[i] ^ dbMask[i];
  }
  final Uint8List lHash = _sha256(Uint8List(0));
  bool ok = y == 0;
  for (int i = 0; i < hLen; i++) {
    if (lHash[i] != db[i]) ok = false;
  }
  int idx = hLen;
  while (idx < db.length && db[idx] == 0) {
    idx++;
  }
  if (idx >= db.length || db[idx] != 1) {
    ok = false;
  } else {
    idx++;
  }
  if (!ok) throw const FormatException('erreur de déchiffrement');
  return Uint8List.sublistView(db, idx);
}

// ─── Génération RSA-2048 (Miller-Rabin) ──────────────────────────────────────

List<BigInt>? _smallPrimes;

List<BigInt> _getSmallPrimes() {
  if (_smallPrimes != null) return _smallPrimes!;
  const int limit = 10000;
  final Uint8List sieve = Uint8List(limit + 1);
  final List<BigInt> primes = <BigInt>[];
  for (int i = 2; i <= limit; i++) {
    if (sieve[i] == 0) {
      primes.add(BigInt.from(i));
      for (int j = i * i; j <= limit; j += i) {
        sieve[j] = 1;
      }
    }
  }
  return _smallPrimes = primes;
}

bool _isProbablePrime(BigInt n, {int rounds = 12}) {
  if (n < BigInt.two) return false;
  for (final BigInt p in _getSmallPrimes()) {
    if (n == p) return true;
    if (n % p == BigInt.zero) return false;
  }
  BigInt d = n - BigInt.one;
  int r = 0;
  while (d % BigInt.two == BigInt.zero) {
    d = d >> 1;
    r++;
  }
  final int nBytes = (n.bitLength + 7) >> 3;
  final BigInt nMinus3 = n - BigInt.from(3);
  for (int i = 0; i < rounds; i++) {
    // base uniforme dans [2, n-2] par modulo direct (jamais de boucle de rejet)
    final BigInt a =
        BigInt.two + (_os2ip(_randomBytes(nBytes + 16)) % nMinus3);
    BigInt x = a.modPow(d, n);
    if (x == BigInt.one || x == n - BigInt.one) continue;
    bool composite = true;
    for (int j = 1; j < r; j++) {
      x = (x * x) % n;
      if (x == n - BigInt.one) {
        composite = false;
        break;
      }
    }
    if (composite) return false;
  }
  return true;
}

BigInt _randomBits(int bits) {
  final int bytes = (bits + 7) >> 3;
  final Uint8List b = _randomBytes(bytes);
  b[0] &= 0xff >> (bytes * 8 - bits);
  return _os2ip(b);
}

BigInt _generatePrime(int bits) {
  final BigInt e = BigInt.from(65537); // BigInt.from n'est pas const
  while (true) {
    final BigInt c =
        _randomBits(bits) | (BigInt.one << (bits - 1)) | BigInt.one;
    // Garantir gcd(p-1, e) = 1 (sinon d n'existe pas)
    if ((c - BigInt.one) % e == BigInt.zero) continue;
    if (_isProbablePrime(c)) return c;
  }
}

/// Génère une paire RSA-2048 (exposant 65537, CRT complet). Retourne le JSON
/// hexadécimal de la clé privée (types simples → envoyable depuis un isolate).
Map<String, String> generateRsaKeyPairJson() {
  final BigInt e = BigInt.from(65537); // BigInt.from n'est pas const
  while (true) {
    final BigInt p = _generatePrime(1024);
    final BigInt q = _generatePrime(1024);
    if (p == q) continue;
    final BigInt diff = p > q ? p - q : q - p;
    if (diff < (BigInt.one << 200)) continue; // |p-q| assez grand
    final BigInt n = p * q;
    if ((n >> 2047) != BigInt.one) continue; // exactement 2048 bits
    final BigInt phi = (p - BigInt.one) * (q - BigInt.one);
    final BigInt d = _modInverse(e, phi);
    if (d == -BigInt.one) continue;
    return <String, String>{
      'n': n.toRadixString(16),
      'e': e.toRadixString(16),
      'd': d.toRadixString(16),
      'p': p.toRadixString(16),
      'q': q.toRadixString(16),
      'dp': (d % (p - BigInt.one)).toRadixString(16),
      'dq': (d % (q - BigInt.one)).toRadixString(16),
      'qi': _modInverse(q, p).toRadixString(16),
    };
  }
}

BigInt _modInverse(BigInt a, BigInt m) {
  // Euclide étendu itératif : oldR = pgcd(a, m), oldS = coefficient de a.
  a = a % m;
  BigInt oldR = a, r = m;
  BigInt oldS = BigInt.one, s = BigInt.zero;
  while (r != BigInt.zero) {
    final BigInt q = oldR ~/ r;
    final BigInt tR = oldR - q * r;
    oldR = r;
    r = tR;
    final BigInt tS = oldS - q * s;
    oldS = s;
    s = tS;
  }
  if (oldR != BigInt.one) return -BigInt.one; // pas inversible
  return ((oldS % m) + m) % m;
}

// ─── RSA primitif ────────────────────────────────────────────────────────────

BigInt _rsaPublic(BigInt m, BigInt n, BigInt e) {
  if (m < BigInt.zero || m >= n) {
    throw const FormatException('représentation hors intervalle');
  }
  return m.modPow(e, n);
}

BigInt _rsaPrivateCRT(BigInt c, ConnectPrivateKey key) {
  final BigInt m1 = (c % key.p).modPow(key.dp, key.p);
  final BigInt m2 = (c % key.q).modPow(key.dq, key.q);
  BigInt h = ((key.qi * (m1 - m2)) % key.p + key.p) % key.p;
  return m2 + h * key.q;
}

// ─── DER — SubjectPublicKeyInfo (interoperable WebCrypto) ────────────────────

Uint8List _derLen(int n) {
  if (n < 128) return Uint8List.fromList(<int>[n]);
  String h = n.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  final Uint8List b = _hexToBytes(h);
  return Uint8List.fromList(<int>[0x80 | b.length, ...b]);
}

Uint8List _derSeq(List<Uint8List> parts) {
  final BytesBuilder body = BytesBuilder(copy: false);
  for (final Uint8List p in parts) {
    body.add(p);
  }
  final Uint8List content = body.takeBytes();
  return Uint8List.fromList(<int>[0x30, ..._derLen(content.length), ...content]);
}

Uint8List _derInt(BigInt big) {
  String h = big.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  Uint8List b = _hexToBytes(h);
  if (b[0] >= 0x80) b = Uint8List.fromList(<int>[0, ...b]); // entier positif
  return Uint8List.fromList(<int>[0x02, ..._derLen(b.length), ...b]);
}

/// SEQUENCE { SEQUENCE { OID rsaEncryption, NULL }, BIT STRING { n, e } }
Uint8List exportSpki(BigInt n, BigInt e) {
  final Uint8List oid = Uint8List.fromList(const <int>[
    0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
  ]);
  final Uint8List alg = Uint8List.fromList(<int>[...oid, 0x05, 0x00]);
  final Uint8List inner = _derSeq(<Uint8List>[_derInt(n), _derInt(e)]);
  final Uint8List bitString = Uint8List.fromList(
      <int>[0x03, ..._derLen(inner.length + 1), 0x00, ...inner]);
  final Uint8List algSeq = _derSeq(<Uint8List>[alg]);
  return Uint8List.fromList(
      <int>[0x30, ..._derLen(algSeq.length + bitString.length), ...algSeq, ...bitString]);
}

class _DerTlv {
  const _DerTlv(this.tag, this.value);
  final int tag;
  final Uint8List value;
}

class _DerReader {
  _DerReader(this.b);
  final Uint8List b;
  int i = 0;

  _DerTlv readTlv() {
    if (i >= b.length) throw const FormatException('DER tronqué');
    final int tag = b[i++];
    int len = b[i++];
    if (len & 0x80 != 0) {
      final int n = len & 0x7f;
      len = 0;
      for (int k = 0; k < n; k++) {
        len = (len << 8) | b[i++];
      }
    }
    if (i + len > b.length) throw const FormatException('DER tronqué');
    final Uint8List v = Uint8List.sublistView(b, i, i + len);
    i += len;
    return _DerTlv(tag, v);
  }

  _DerTlv expectSeq() {
    final _DerTlv t = readTlv();
    if (t.tag != 0x30) throw const FormatException('SEQUENCE attendue');
    return t;
  }

  BigInt readInt() {
    final _DerTlv t = readTlv();
    if (t.tag != 0x02) throw const FormatException('INTEGER attendu');
    return _os2ip(t.value);
  }
}

/// Parse un SPKI base64 (format WebCrypto / serveur) → (n, e).
({BigInt n, BigInt e}) importSpki(String b64) {
  final Uint8List buf = base64Decode(
      b64.startsWith('E2E:') ? b64.substring(4) : b64);
  final _DerTlv outer = _DerReader(buf).expectSeq(); // SPKI racine
  final _DerReader inside = _DerReader(outer.value);
  inside.expectSeq(); // AlgorithmIdentifier (OID rsaEncryption + NULL)
  final _DerTlv bit = inside.readTlv(); // BIT STRING
  if (bit.tag != 0x03 || bit.value.isEmpty) {
    throw const FormatException('BIT STRING attendu');
  }
  // bit.value[0] = octet « unused bits » (0) puis SEQUENCE { n, e }
  final _DerTlv rsaSeq = _DerReader(
          Uint8List.sublistView(bit.value, 1))
      .expectSeq();
  final _DerReader ints = _DerReader(rsaSeq.value);
  final BigInt n = ints.readInt();
  final BigInt e = ints.readInt();
  return (n: n, e: e);
}

// ─── Service singleton ───────────────────────────────────────────────────────

class ConnectCrypto {
  ConnectCrypto._();
  static final ConnectCrypto i = ConnectCrypto._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _kPrivKey = 'helm_connect_e2e_private_key';

  ConnectPrivateKey? _private;
  String? _publicSpkiB64;

  /// Contenu chiffré E2E (« E2E:… », miroir de isEncrypted du web).
  bool isEncrypted(String? content) =>
      content != null && content.startsWith('E2E:');

  bool get hasPrivateKey => _private != null;

  /// Clé publique SPKI base64 (null si aucune paire n'existe encore).
  String? get publicKeyBase64 => _publicSpkiB64;

  /// Charge la paire existante ou en génère une nouvelle (isolate, une seule
  /// fois). Retourne true si une NOUVELLE paire a été générée — l'appelant
  /// doit alors la publier via POST /chat/keys (comportement web).
  Future<bool> ensureKeys() async {
    if (_private != null) return false;
    try {
      final String? stored = await _storage.read(key: _kPrivKey);
      if (stored != null && stored.isNotEmpty) {
        final ConnectPrivateKey? key =
            ConnectPrivateKey.fromJson(jsonDecode(stored));
        if (key != null) {
          _private = key;
          _publicSpkiB64 =
              base64Encode(exportSpki(key.n, key.e));
          return false;
        }
      }
    } catch (_) {/* stockage illisible → régénérer */}

    // Génération en arrière-plan (peut prendre plusieurs secondes sur
    // appareil modeste — l'UI reste fluide, l'appelant est await-é).
    final Map<String, String> generated = await Isolate.run(generateRsaKeyPairJson);
    final ConnectPrivateKey key = ConnectPrivateKey.fromJson(generated)!;
    await _storage.write(key: _kPrivKey, value: jsonEncode(generated));
    _private = key;
    _publicSpkiB64 = base64Encode(exportSpki(key.n, key.e));
    return true;
  }

  /// Chiffre pour le destinataire (clé publique SPKI base64). Repli CLAIR en
  /// cas d'échec — exactement comme encryptMessage du web.
  Future<String> encryptMessage(String plaintext, String? recipientPublicKeyBase64) async {
    if (recipientPublicKeyBase64 == null || recipientPublicKeyBase64.isEmpty) {
      return plaintext;
    }
    try {
      final ({BigInt n, BigInt e}) pub = importSpki(recipientPublicKeyBase64);
      final int k = (pub.n.bitLength + 7) >> 3;
      final Uint8List em = _oaepEncode(Uint8List.fromList(utf8.encode(plaintext)), k);
      final Uint8List ct = _i2osp(_rsaPublic(_os2ip(em), pub.n, pub.e), k);
      return 'E2E:${base64Encode(ct)}';
    } catch (_) {
      return plaintext;
    }
  }

  /// Déchiffre un message « E2E:… ». Messages d'erreur identiques au web.
  Future<String> decryptMessage(String ciphertext) async {
    if (!isEncrypted(ciphertext)) return ciphertext;
    if (_private == null) return '🔒 Message chiffré (clé privée manquante)';
    try {
      final List<String?> out = await decryptMany(<String>[ciphertext]);
      return out[0] ?? '🔒 Message chiffré (déchiffrement impossible)';
    } catch (_) {
      return '🔒 Message chiffré (déchiffrement impossible)';
    }
  }

  /// Déchiffrement PAR LOTS dans un isolate — retourne null pour chaque
  /// cryptogramme impossible à déchiffrer (clé absente ou corrompue).
  Future<List<String?>> decryptMany(List<String> ciphertexts) async {
    if (ciphertexts.isEmpty) return const <String?>[];
    final ConnectPrivateKey? key = _private;
    if (key == null) {
      return List<String?>.filled(ciphertexts.length, null);
    }
    final Map<String, String> keyJson = key.toJson();
    final List<String> inputs = List<String>.from(ciphertexts);
    return Isolate.run(() {
      final ConnectPrivateKey k = ConnectPrivateKey.fromJson(keyJson)!;
      final int modLen = (k.n.bitLength + 7) >> 3;
      return <String?>[
        for (final String c in inputs) _decryptOne(c, k, modLen),
      ];
    });
  }

  static String? _decryptOne(String ciphertext, ConnectPrivateKey k, int modLen) {
    try {
      if (!ciphertext.startsWith('E2E:')) return ciphertext;
      final Uint8List ct = base64Decode(ciphertext.substring(4));
      if (ct.length != modLen) return null;
      final BigInt m = _rsaPrivateCRT(_os2ip(ct), k);
      final Uint8List em = _i2osp(m, modLen);
      return utf8.decode(_oaepDecode(em, modLen));
    } catch (_) {
      return null;
    }
  }
}
