import 'signed_envelope.dart';

/// Public keys whose signatures the app accepts for clinical settings and the
/// clinic list.
///
/// EMPTY ON PURPOSE. The team that signs the files generates the key pair
/// (`python3 tool/sign_payload.py --generate-key`), keeps the private key
/// offline, and puts the public key here. Until then no signed file is ever
/// accepted: the built-in settings and clinic list stay in force. That is the
/// safe way to fail.
///
/// To replace a key without stranding phones that have not updated: ship a
/// version that lists both the old and the new key, sign with the new one, and
/// remove the old one in a later version.
const List<TrustedKey> kTrustedKeys = <TrustedKey>[];
