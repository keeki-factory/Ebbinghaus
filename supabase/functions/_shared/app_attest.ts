// App Attest verification for Edge Functions.
//
// Follows Apple's "Validating apps that connect to your server":
// https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
//
// Attestation (once per device key):
//   1. x5c chain -> Apple App Attestation Root CA
//   2. nonce = SHA256(authData || SHA256(challenge)) equals the credCert extension 1.2.840.113635.100.8.2
//   3. SHA256(credCert public key) equals keyId
//   4. authData.rpIdHash equals SHA256("<TeamID>.<BundleID>")
//   5. authData.counter == 0, aaguid is appattest / appattestdevelop, credentialId equals keyId
// Assertion (every request):
//   1. nonce = SHA256(authenticatorData || SHA256(clientData))
//   2. ECDSA P-256 signature over nonce verifies with the stored public key
//   3. rpIdHash matches, counter is greater than the stored counter

import * as x509 from "@peculiar/x509";
import { decode as cborDecode } from "cborg";
import { p256 } from "@noble/curves/p256";
import { p384 } from "@noble/curves/p384";

x509.cryptoProvider.set(crypto);

// https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem
// SHA-256 fingerprint: 1C:B9:82:3B:A2:8B:A6:AD:2D:33:A0:06:94:1D:E2:AE:4F:51:3E:F1:D4:E8:31:B9:F7:E0:FA:7B:62:42:C9:32
const APPLE_APP_ATTESTATION_ROOT_CA = `-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----`;

const NONCE_EXTENSION_OID = "1.2.840.113635.100.8.2";
const encoder = new TextEncoder();
const AAGUID_PRODUCTION = encoder.encode("appattest\0\0\0\0\0\0\0");
const AAGUID_DEVELOPMENT = encoder.encode("appattestdevelop");

export type AppAttestEnvironment = "development" | "production";

export class AppAttestError extends Error {}

export type VerifiedAttestation = {
  /** SubjectPublicKeyInfo (DER) of the device key, base64. */
  publicKeySPKI: string;
  environment: AppAttestEnvironment;
  /** App Attest receipt, base64. Kept for optional fraud-risk checks. */
  receipt: string;
};

export async function verifyAttestation(params: Parameters<typeof verifyAttestationUnchecked>[0]) {
  return await asAppAttestError(() => verifyAttestationUnchecked(params));
}

/** Verifies an assertion and returns the new sign counter. */
export async function verifyAssertion(params: Parameters<typeof verifyAssertionUnchecked>[0]) {
  return await asAppAttestError(() => verifyAssertionUnchecked(params));
}

/** Malformed input (CBOR, ASN.1) must be reported as a rejection, not as a server error. */
async function asAppAttestError<T>(operation: () => Promise<T>): Promise<T> {
  try {
    return await operation();
  } catch (error) {
    if (error instanceof AppAttestError) throw error;
    throw new AppAttestError(`Malformed App Attest data: ${error instanceof Error ? error.message : error}`);
  }
}

async function verifyAttestationUnchecked(params: {
  keyID: string;
  attestation: Uint8Array;
  challenge: Uint8Array;
  appID: string;
  allowDevelopment: boolean;
  now?: Date;
  /** Tests only. Production always pins Apple's root. */
  rootCertificatePEM?: string;
}): Promise<VerifiedAttestation> {
  const now = params.now ?? new Date();
  const keyIDBytes = decodeBase64(params.keyID);
  if (keyIDBytes.length !== 32) throw new AppAttestError("Invalid key identifier.");

  const object = cborDecode(params.attestation) as {
    fmt?: unknown;
    attStmt?: { x5c?: unknown; receipt?: unknown };
    authData?: unknown;
  };
  if (object?.fmt !== "apple-appattest") throw new AppAttestError("Unexpected attestation format.");
  const x5c = object.attStmt?.x5c;
  const receipt = object.attStmt?.receipt;
  const authData = object.authData;
  if (
    !Array.isArray(x5c) || x5c.length < 2 || !x5c.every(isBytes) ||
    !isBytes(receipt) || !isBytes(authData)
  ) {
    throw new AppAttestError("Malformed attestation object.");
  }

  // 1. Certificate chain.
  const credentialCertificate = new x509.X509Certificate(toArrayBuffer(x5c[0]));
  const intermediateCertificate = new x509.X509Certificate(toArrayBuffer(x5c[1]));
  const rootCertificate = new x509.X509Certificate(
    params.rootCertificatePEM ?? APPLE_APP_ATTESTATION_ROOT_CA,
  );
  // Not certificate.verify(): Apple's P-384 intermediate signs the credential certificate with
  // ECDSA SHA-256, and the Edge Runtime's WebCrypto rejects that curve/hash pair ("Not implemented").
  const chainIsValid =
    await verifyCertificate(credentialCertificate, intermediateCertificate, now) &&
    await verifyCertificate(intermediateCertificate, rootCertificate, now) &&
    await verifyCertificate(rootCertificate, rootCertificate, now);
  if (!chainIsValid) throw new AppAttestError("Attestation certificate chain is invalid.");

  // 2. Nonce.
  const clientDataHash = await sha256(params.challenge);
  const expectedNonce = await sha256(concat(authData, clientDataHash));
  const extension = credentialCertificate.getExtension(NONCE_EXTENSION_OID);
  if (!extension) throw new AppAttestError("Attestation nonce extension is missing.");
  const certificateNonce = readNonceExtension(new Uint8Array(extension.value));
  if (!equalBytes(certificateNonce, expectedNonce)) throw new AppAttestError("Attestation nonce mismatch.");

  // 3. Public key identifier.
  const publicKeySPKI = new Uint8Array(credentialCertificate.publicKey.rawData);
  const publicKey = parseECPublicKey(publicKeySPKI);
  if (publicKey.curve !== p256) throw new AppAttestError("Unexpected public key format.");
  if (!equalBytes(await sha256(publicKey.point), keyIDBytes)) {
    throw new AppAttestError("Attested key does not match the key identifier.");
  }

  // 4-5. Authenticator data.
  const parsed = parseAuthenticatorData(authData, true);
  if (!equalBytes(parsed.rpIDHash, await sha256(encoder.encode(params.appID)))) {
    throw new AppAttestError("Attestation was produced for another app.");
  }
  if (parsed.counter !== 0) throw new AppAttestError("Attestation counter must be zero.");
  let environment: AppAttestEnvironment;
  if (equalBytes(parsed.aaguid!, AAGUID_PRODUCTION)) {
    environment = "production";
  } else if (equalBytes(parsed.aaguid!, AAGUID_DEVELOPMENT)) {
    environment = "development";
  } else {
    throw new AppAttestError("Unknown App Attest environment.");
  }
  if (environment === "development" && !params.allowDevelopment) {
    throw new AppAttestError("Development attestations are not accepted.");
  }
  if (!equalBytes(parsed.credentialID!, keyIDBytes)) {
    throw new AppAttestError("Credential identifier does not match the key identifier.");
  }

  return {
    publicKeySPKI: encodeBase64(publicKeySPKI),
    environment,
    receipt: encodeBase64(receipt),
  };
}

async function verifyAssertionUnchecked(params: {
  assertion: Uint8Array;
  clientData: Uint8Array;
  publicKeySPKI: string;
  appID: string;
  previousCounter: number;
}): Promise<number> {
  const object = cborDecode(params.assertion) as { signature?: unknown; authenticatorData?: unknown };
  const signature = object?.signature;
  const authenticatorData = object?.authenticatorData;
  if (!isBytes(signature) || !isBytes(authenticatorData)) {
    throw new AppAttestError("Malformed assertion object.");
  }

  const clientDataHash = await sha256(params.clientData);
  const nonce = await sha256(concat(authenticatorData, clientDataHash));
  const key = await crypto.subtle.importKey(
    "spki",
    toArrayBuffer(decodeBase64(params.publicKeySPKI)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["verify"],
  );
  const signatureIsValid = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    toArrayBuffer(derSignatureToRaw(signature, 32)),
    toArrayBuffer(nonce),
  );
  if (!signatureIsValid) throw new AppAttestError("Assertion signature is invalid.");

  const parsed = parseAuthenticatorData(authenticatorData, false);
  if (!equalBytes(parsed.rpIDHash, await sha256(encoder.encode(params.appID)))) {
    throw new AppAttestError("Assertion was produced for another app.");
  }
  if (parsed.counter <= params.previousCounter) {
    throw new AppAttestError("Assertion counter did not increase.");
  }
  return parsed.counter;
}

// ---------------------------------------------------------------------------
// Helpers

type AuthenticatorData = {
  rpIDHash: Uint8Array;
  counter: number;
  aaguid?: Uint8Array;
  credentialID?: Uint8Array;
};

function parseAuthenticatorData(data: Uint8Array, hasAttestedCredential: boolean): AuthenticatorData {
  if (data.length < 37) throw new AppAttestError("Authenticator data is too short.");
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const result: AuthenticatorData = {
    rpIDHash: data.slice(0, 32),
    counter: view.getUint32(33),
  };
  if (hasAttestedCredential) {
    if (data.length < 55) throw new AppAttestError("Authenticator data has no credential.");
    result.aaguid = data.slice(37, 53);
    const credentialIDLength = view.getUint16(53);
    if (data.length < 55 + credentialIDLength) throw new AppAttestError("Credential identifier is truncated.");
    result.credentialID = data.slice(55, 55 + credentialIDLength);
  }
  return result;
}

/** extnValue = SEQUENCE { [1] EXPLICIT OCTET STRING nonce } */
function readNonceExtension(value: Uint8Array): Uint8Array {
  const sequence = readDER(value, 0, 0x30);
  const tagged = readDER(value, sequence.contentStart, 0xa1);
  const octets = readDER(value, tagged.contentStart, 0x04);
  return value.slice(octets.contentStart, octets.contentEnd);
}

function readDER(bytes: Uint8Array, offset: number, expectedTag: number) {
  if (bytes[offset] !== expectedTag) throw new AppAttestError("Unexpected DER structure.");
  let position = offset + 1;
  let length = bytes[position++];
  if (length === undefined) throw new AppAttestError("Truncated DER.");
  if (length & 0x80) {
    const lengthBytes = length & 0x7f;
    if (lengthBytes < 1 || lengthBytes > 2) throw new AppAttestError("Unsupported DER length.");
    length = 0;
    for (let index = 0; index < lengthBytes; index++) length = (length << 8) | bytes[position++];
  }
  const contentEnd = position + length;
  if (contentEnd > bytes.length) throw new AppAttestError("Truncated DER.");
  return { contentStart: position, contentEnd };
}

// DER-encoded OBJECT IDENTIFIER contents.
const OID_EC_PUBLIC_KEY = Uint8Array.from([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]); // 1.2.840.10045.2.1
const OID_P256 = Uint8Array.from([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]); // 1.2.840.10045.3.1.7
const OID_P384 = Uint8Array.from([0x2b, 0x81, 0x04, 0x00, 0x22]); // 1.3.132.0.34
const OID_ECDSA_SHA256 = Uint8Array.from([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]); // 1.2.840.10045.4.3.2
const OID_ECDSA_SHA384 = Uint8Array.from([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03]); // 1.2.840.10045.4.3.3

type ECCurve = typeof p256 | typeof p384;

/** SubjectPublicKeyInfo = SEQUENCE { SEQUENCE { ecPublicKey, namedCurve }, BIT STRING point } */
function parseECPublicKey(spki: Uint8Array): { curve: ECCurve; point: Uint8Array } {
  const outer = readDER(spki, 0, 0x30);
  if (outer.contentEnd !== spki.length) throw new AppAttestError("Unexpected public key format.");
  const algorithm = readDER(spki, outer.contentStart, 0x30);
  const keyType = readDER(spki, algorithm.contentStart, 0x06);
  const curveOID = readDER(spki, keyType.contentEnd, 0x06);
  if (!equalBytes(spki.slice(keyType.contentStart, keyType.contentEnd), OID_EC_PUBLIC_KEY)) {
    throw new AppAttestError("Unexpected public key format.");
  }
  const curveBytes = spki.slice(curveOID.contentStart, curveOID.contentEnd);
  const [curve, pointLength] = equalBytes(curveBytes, OID_P256)
    ? [p256, 65]
    : equalBytes(curveBytes, OID_P384)
    ? [p384, 97]
    : [undefined, 0];
  if (!curve) throw new AppAttestError("Unsupported public key curve.");
  const bitString = readDER(spki, algorithm.contentEnd, 0x03);
  // BIT STRING = 0x00 (no unused bits) || 0x04 || X || Y
  const point = spki.slice(bitString.contentStart + 1, bitString.contentEnd);
  if (spki[bitString.contentStart] !== 0 || point.length !== pointLength || point[0] !== 0x04) {
    throw new AppAttestError("Unexpected public key format.");
  }
  return { curve, point };
}

/**
 * Checks the validity period and that `issuer`'s key signed `certificate`.
 * Certificate = SEQUENCE { tbsCertificate, signatureAlgorithm, BIT STRING signature }
 */
async function verifyCertificate(
  certificate: x509.X509Certificate,
  issuer: x509.X509Certificate,
  now: Date,
): Promise<boolean> {
  if (now < certificate.notBefore || now > certificate.notAfter) return false;

  const der = new Uint8Array(certificate.rawData);
  const outer = readDER(der, 0, 0x30);
  if (outer.contentEnd !== der.length) throw new AppAttestError("Unexpected certificate format.");
  const tbs = readDER(der, outer.contentStart, 0x30);
  const tbsBytes = der.slice(outer.contentStart, tbs.contentEnd);
  const algorithm = readDER(der, tbs.contentEnd, 0x30);
  const algorithmOID = readDER(der, algorithm.contentStart, 0x06);
  const oid = der.slice(algorithmOID.contentStart, algorithmOID.contentEnd);
  const hash = equalBytes(oid, OID_ECDSA_SHA256)
    ? "SHA-256"
    : equalBytes(oid, OID_ECDSA_SHA384)
    ? "SHA-384"
    : undefined;
  if (!hash) throw new AppAttestError("Unsupported certificate signature algorithm.");
  const bitString = readDER(der, algorithm.contentEnd, 0x03);
  if (der[bitString.contentStart] !== 0) throw new AppAttestError("Unexpected certificate format.");
  const signature = der.slice(bitString.contentStart + 1, bitString.contentEnd);

  const issuerKey = parseECPublicKey(new Uint8Array(issuer.publicKey.rawData));
  const digest = new Uint8Array(await crypto.subtle.digest(hash, toArrayBuffer(tbsBytes)));
  try {
    return issuerKey.curve.verify(signature, digest, issuerKey.point, {
      prehash: false,
      lowS: false,
      format: "der",
    });
  } catch {
    return false;
  }
}

function derSignatureToRaw(der: Uint8Array, size: number): Uint8Array {
  const sequence = readDER(der, 0, 0x30);
  const r = readDER(der, sequence.contentStart, 0x02);
  const s = readDER(der, r.contentEnd, 0x02);
  const raw = new Uint8Array(size * 2);
  raw.set(integerToFixed(der.slice(r.contentStart, r.contentEnd), size), 0);
  raw.set(integerToFixed(der.slice(s.contentStart, s.contentEnd), size), size);
  return raw;
}

function integerToFixed(integer: Uint8Array, size: number): Uint8Array {
  let start = 0;
  while (start < integer.length - 1 && integer[start] === 0) start++;
  const trimmed = integer.slice(start);
  if (trimmed.length > size) throw new AppAttestError("Invalid signature integer.");
  const output = new Uint8Array(size);
  output.set(trimmed, size - trimmed.length);
  return output;
}

function isBytes(value: unknown): value is Uint8Array {
  return value instanceof Uint8Array;
}

export async function sha256(data: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", toArrayBuffer(data)));
}

function concat(a: Uint8Array, b: Uint8Array): Uint8Array {
  const output = new Uint8Array(a.length + b.length);
  output.set(a, 0);
  output.set(b, a.length);
  return output;
}

function equalBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let index = 0; index < a.length; index++) difference |= a[index] ^ b[index];
  return difference === 0;
}

function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
}

export function encodeBase64(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

export function decodeBase64(value: string): Uint8Array {
  try {
    const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
    const binary = atob(normalized + "=".repeat((4 - normalized.length % 4) % 4));
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    throw new AppAttestError("Invalid base64 value.");
  }
}
