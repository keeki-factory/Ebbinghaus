// Run: deno test --config supabase/functions/api/deno.json supabase/functions/_shared/app_attest_test.ts
// Uses a self-generated certificate chain (the Apple root is replaced only through the
// test-only `rootCertificatePEM` parameter) and a self-generated P-256 key.

import * as x509 from "@peculiar/x509";
import { encode } from "cborg";
import { p384 } from "@noble/curves/p384";
import { encodeBase64, sha256, verifyAssertion, verifyAttestation } from "./app_attest.ts";

x509.cryptoProvider.set(crypto);
const appID = "TEAMID1234.com.example.app";
const alg384 = { name: "ECDSA", namedCurve: "P-384", hash: "SHA-384" };
const alg256 = { name: "ECDSA", namedCurve: "P-256", hash: "SHA-256" };

async function rejects(operation: () => Promise<unknown>, message: string) {
  try {
    await operation();
  } catch (error) {
    if (!(error instanceof Error) || !error.message.includes(message)) {
      throw new Error(`Expected "${message}", got ${error}`);
    }
    return;
  }
  throw new Error(`Expected rejection: ${message}`);
}

function rawToDer(raw: Uint8Array) {
  const int = (bytes: Uint8Array) => {
    let index = 0;
    while (index < bytes.length - 1 && bytes[index] === 0) index++;
    bytes = bytes.slice(index);
    if (bytes[0] & 0x80) bytes = new Uint8Array([0, ...bytes]);
    return new Uint8Array([2, bytes.length, ...bytes]);
  };
  const r = int(raw.slice(0, 32));
  const s = int(raw.slice(32));
  return new Uint8Array([0x30, r.length + s.length, ...r, ...s]);
}

// Apple's intermediate (P-384) signs the credential certificate with ECDSA SHA-256, a pair
// WebCrypto in Deno / the Edge Runtime cannot sign or verify. Re-sign such a certificate here.
function derElement(tag: number, content: Uint8Array) {
  const length = content.length < 0x80
    ? [content.length]
    : content.length < 0x100
    ? [0x81, content.length]
    : [0x82, content.length >> 8, content.length & 0xff];
  return new Uint8Array([tag, ...length, ...content]);
}

function derChildren(bytes: Uint8Array): Uint8Array[] {
  const children: Uint8Array[] = [];
  let offset = 0;
  while (offset < bytes.length) {
    let position = offset + 1;
    let length = bytes[position++];
    if (length & 0x80) {
      const count = length & 0x7f;
      length = 0;
      for (let index = 0; index < count; index++) length = (length << 8) | bytes[position++];
    }
    children.push(bytes.slice(offset, position + length));
    offset = position + length;
  }
  return children;
}

/** Contents of a DER element (strips tag and length). */
function contentOf(element: Uint8Array) {
  const first = element[1];
  return element.slice(first & 0x80 ? 2 + (first & 0x7f) : 2);
}

const sha384OID = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03];
function replaceSHA384WithSHA256(bytes: Uint8Array) {
  const output = bytes.slice();
  for (let index = 0; index + sha384OID.length <= output.length; index++) {
    if (sha384OID.every((byte, offset) => output[index + offset] === byte)) output[index + sha384OID.length - 1] = 0x02;
  }
  return output;
}

async function resignWithSHA256(certificate: x509.X509Certificate, issuerKey: CryptoKey) {
  const [tbs, algorithm] = derChildren(contentOf(new Uint8Array(certificate.rawData)));
  const newTBS = replaceSHA384WithSHA256(tbs);
  const jwk = await crypto.subtle.exportKey("jwk", issuerKey);
  const privateKey = Uint8Array.from(atob(jwk.d!.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
  const signature = p384.sign(await sha256(newTBS), privateKey, { lowS: false }).toDERRawBytes();
  return new Uint8Array(derElement(0x30, new Uint8Array([
    ...newTBS,
    ...replaceSHA384WithSHA256(algorithm),
    ...derElement(0x03, new Uint8Array([0, ...signature])),
  ])));
}

const deviceKeys = await crypto.subtle.generateKey(alg256, true, ["sign", "verify"]);
const spki = new Uint8Array(await crypto.subtle.exportKey("spki", deviceKeys.publicKey));
const publicKeySPKI = encodeBase64(spki);
const keyIDBytes = await sha256(spki.slice(26));

async function makeAssertion(clientData: Uint8Array, counter: number, rp = appID) {
  const authenticatorData = new Uint8Array(37);
  authenticatorData.set(await sha256(new TextEncoder().encode(rp)), 0);
  new DataView(authenticatorData.buffer).setUint32(33, counter);
  const nonce = await sha256(new Uint8Array([...authenticatorData, ...(await sha256(clientData))]));
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, deviceKeys.privateKey, new Uint8Array(nonce)));
  return encode({ signature: rawToDer(signature), authenticatorData });
}

Deno.test("assertion: valid, tampered, replayed, other app", async () => {
  const body = new TextEncoder().encode('{"action":"problems.list","challengeId":"x"}');
  const counter = await verifyAssertion({ assertion: await makeAssertion(body, 5), clientData: body, publicKeySPKI, appID, previousCounter: 4 });
  if (counter !== 5) throw new Error("counter");
  await rejects(async () => verifyAssertion({ assertion: await makeAssertion(body, 5), clientData: new TextEncoder().encode("{}"), publicKeySPKI, appID, previousCounter: 4 }), "signature is invalid");
  await rejects(async () => verifyAssertion({ assertion: await makeAssertion(body, 4), clientData: body, publicKeySPKI, appID, previousCounter: 4 }), "did not increase");
  await rejects(async () => verifyAssertion({ assertion: await makeAssertion(body, 9, "X.other"), clientData: body, publicKeySPKI, appID, previousCounter: 4 }), "another app");
  await rejects(() => verifyAssertion({ assertion: new Uint8Array([1, 2, 3]), clientData: body, publicKeySPKI, appID, previousCounter: 0 }), "Malformed");
});

Deno.test("attestation: synthetic chain", async () => {
  const rootKeys = await crypto.subtle.generateKey(alg384, true, ["sign", "verify"]);
  const interKeys = await crypto.subtle.generateKey(alg384, true, ["sign", "verify"]);
  const notBefore = new Date(Date.now() - 3600e3);
  const notAfter = new Date(Date.now() + 3600e3);
  const root = await x509.X509CertificateGenerator.createSelfSigned({ serialNumber: "01", name: "CN=Test Root", notBefore, notAfter, keys: rootKeys, signingAlgorithm: alg384, extensions: [new x509.BasicConstraintsExtension(true, undefined, true)] });
  const inter = await x509.X509CertificateGenerator.create({ serialNumber: "02", subject: "CN=Inter", issuer: root.subject, notBefore, notAfter, publicKey: interKeys.publicKey, signingKey: rootKeys.privateKey, signingAlgorithm: alg384, extensions: [new x509.BasicConstraintsExtension(true, undefined, true)] });
  const challenge = crypto.getRandomValues(new Uint8Array(32));

  async function build(options: { counter?: number; aaguid?: string; rp?: string; credentialID?: Uint8Array; leafSHA384?: boolean; tamper?: boolean; leafNotAfter?: Date } = {}) {
    const aaguid = new TextEncoder().encode(options.aaguid ?? "appattestdevelop");
    const credentialID = options.credentialID ?? keyIDBytes;
    const authData = new Uint8Array(55 + credentialID.length);
    authData.set(await sha256(new TextEncoder().encode(options.rp ?? appID)), 0);
    new DataView(authData.buffer).setUint32(33, options.counter ?? 0);
    authData.set(aaguid, 37);
    new DataView(authData.buffer).setUint16(53, credentialID.length);
    authData.set(credentialID, 55);
    const nonce = await sha256(new Uint8Array([...authData, ...(await sha256(challenge))]));
    const leaf = await x509.X509CertificateGenerator.create({ serialNumber: "03", subject: "CN=Leaf", issuer: inter.subject, notBefore, notAfter: options.leafNotAfter ?? notAfter, publicKey: deviceKeys.publicKey, signingKey: interKeys.privateKey, signingAlgorithm: alg384, extensions: [new x509.Extension("1.2.840.113635.100.8.2", false, new Uint8Array([0x30, 36, 0xa1, 34, 0x04, 32, ...nonce]))] });
    // Like Apple: P-384 intermediate, SHA-256 signature on the credential certificate.
    const leafDER = options.leafSHA384 ? new Uint8Array(leaf.rawData) : await resignWithSHA256(leaf, interKeys.privateKey);
    const leafHash = (new x509.X509Certificate(leafDER).signatureAlgorithm as { hash: { name: string } }).hash.name;
    if (leafHash !== (options.leafSHA384 ? "SHA-384" : "SHA-256")) throw new Error(`leaf signed with ${leafHash}`);
    if (options.tamper) leafDER[leafDER.length - 10] ^= 0x01;
    return encode({ fmt: "apple-appattest", attStmt: { x5c: [leafDER, new Uint8Array(inter.rawData)], receipt: new Uint8Array([1, 2]) }, authData });
  }

  const base = { keyID: encodeBase64(keyIDBytes), challenge, appID, allowDevelopment: true, rootCertificatePEM: root.toString("pem") };
  if ((await verifyAttestation({ ...base, attestation: await build() })).environment !== "development") throw new Error("dev");
  if ((await verifyAttestation({ ...base, attestation: await build({ aaguid: "appattest\0\0\0\0\0\0\0" }) })).environment !== "production") throw new Error("prod");
  await rejects(async () => verifyAttestation({ ...base, allowDevelopment: false, attestation: await build() }), "Development");
  await rejects(async () => verifyAttestation({ ...base, challenge: new Uint8Array(32), attestation: await build() }), "nonce mismatch");
  await rejects(async () => verifyAttestation({ ...base, attestation: await build({ counter: 1 }) }), "counter must be zero");
  await rejects(async () => verifyAttestation({ ...base, attestation: await build({ rp: "X.y" }) }), "another app");
  await rejects(async () => verifyAttestation({ ...base, keyID: encodeBase64(new Uint8Array(32)), attestation: await build() }), "does not match the key identifier");
  await rejects(async () => verifyAttestation({ ...base, attestation: await build({ credentialID: new Uint8Array(32) }) }), "Credential identifier");
  await rejects(async () => verifyAttestation({ ...base, rootCertificatePEM: undefined, attestation: await build() }), "chain is invalid");
  // SHA-384 leaf signature is accepted as well.
  if ((await verifyAttestation({ ...base, attestation: await build({ leafSHA384: true }) })).environment !== "development") throw new Error("sha384");
  await rejects(async () => verifyAttestation({ ...base, attestation: await build({ tamper: true }) }), "chain is invalid");
  await rejects(async () => verifyAttestation({ ...base, attestation: await build({ leafNotAfter: new Date(Date.now() - 1000) }) }), "chain is invalid");
});
