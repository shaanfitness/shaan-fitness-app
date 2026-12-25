"""Checks the website's Web Push relay (public/_worker.js, /push/keys and /push/send) against independent code:
the message each phone gets is decrypted with the http_ece library (RFC 8188/8291), and the VAPID token is verified
with the cryptography library (RFC 8292). The worker runs in Node with fetch to the push service caught.
Usage: python3 scripts/test-push-relay.py   (needs: pip install http-ece cryptography)"""
import base64
import json
import subprocess
import sys
import time
from pathlib import Path

import http_ece
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

ROOT = Path(__file__).resolve().parent.parent
b64u = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
unb64u = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
ok = True


def check(cond, what):
    global ok
    print(("ok  " if cond else "FAIL ") + what)
    ok = ok and bool(cond)


HARNESS = r"""
import { readFileSync } from 'node:fs'
const src = readFileSync(process.argv[1], 'utf8')
const mod = await import('data:text/javascript;base64,' + Buffer.from(src).toString('base64'))
const sent = []
const realFetch = globalThis.fetch
globalThis.fetch = async (url, init) => {
  sent.push({ url: String(url), headers: init.headers, body: Buffer.from(init.body).toString('base64') })
  return new Response('', { status: String(url).includes('gone') ? 410 : 201 })
}
const call = async (path, body) => {
  const res = await mod.default.fetch(new Request('https://www.shaanfitness.com' + path, { method: 'POST', body: JSON.stringify(body) }), {}, {})
  return { status: res.status, body: await res.json() }
}
const input = JSON.parse(readFileSync(0, 'utf8'))
const keys = await call('/push/keys', {})
const out = { keys }
if (input.send) out.send = await call('/push/send', { vapid: { ...keys.body, subject: 'https://www.shaanfitness.com' }, messages: input.send })
if (input.bad) out.bad = await call('/push/send', input.bad)
out.sent = sent
console.log(JSON.stringify(out))
"""


def run(payload):
    p = subprocess.run(["node", "--input-type=module", "-e", HARNESS, str(ROOT / "public/_worker.js")], input=json.dumps(payload).encode(),
                       capture_output=True, check=True)
    return json.loads(p.stdout)


# A phone: its own key pair and auth secret, as a browser makes them.
phone = ec.generate_private_key(ec.SECP256R1())
phone_pub = phone.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
auth = b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x10\x11\x12\x13\x14\x15\x16"
msg = {"title": "Open the door for Rohit", "body": "The door device hasn’t checked in since 6:02 AM. తలుపు", "url": "/centers/biometric", "tag": "door"}
out = run({"send": [
    {"endpoint": "https://fcm.googleapis.com/fcm/send/abc123", "p256dh": b64u(phone_pub), "auth": b64u(auth), "payload": msg, "urgency": "high", "topic": "door"},
    {"endpoint": "https://web.push.apple.com/gone-one", "p256dh": b64u(phone_pub), "auth": b64u(auth), "payload": "x"},
    {"endpoint": "https://evil.example.com/push", "p256dh": b64u(phone_pub), "auth": b64u(auth), "payload": "x"},
]})
keys = out["keys"]["body"]
check(out["keys"]["status"] == 200 and len(unb64u(keys["public"])) == 65 and len(unb64u(keys["private"])) == 32, "new VAPID keys: 65-byte public, 32-byte private")
res = out["send"]["body"]["results"]
check([r["status"] for r in res] == [201, 410, 0], f"each message's answer is kept (201, 410 gone, refused host): {[r['status'] for r in res]}")
check(len(out["sent"]) == 2 and all("evil" not in s["url"] for s in out["sent"]), "only push services are called")

# The worker sends in parallel, so the order isn't fixed: take the message that went to FCM.
first = next(s for s in out["sent"] if "fcm.googleapis.com" in s["url"])
h = first["headers"]
check(h["Content-Encoding"] == "aes128gcm" and h["Urgency"] == "high" and h["Topic"] == "door" and h["TTL"] == "86400", "headers: aes128gcm, urgency, topic, TTL")
# The phone decrypts it, with an independent implementation.
plain = http_ece.decrypt(base64.b64decode(first["body"]), private_key=phone, auth_secret=auth, version="aes128gcm")
check(json.loads(plain.decode()) == msg, "the phone decrypts the exact message (http_ece)")

# The push service checks the VAPID token.
m = h["Authorization"]
check(m.startswith("vapid t=") and ", k=" in m, "Authorization: vapid t=…, k=…")
token, k = m[len("vapid t="):].split(", k=")
check(k == keys["public"], "k is the gym's public key")
head, body, sig = token.split(".")
claims = json.loads(unb64u(body))
check(json.loads(unb64u(head)) == {"typ": "JWT", "alg": "ES256"}, "ES256 token")
check(claims["aud"] == "https://fcm.googleapis.com" and claims["sub"] == "https://www.shaanfitness.com" and time.time() < claims["exp"] <= time.time() + 24 * 3600,
      "aud is the push service, sub the website, expiry within a day")
pub = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), unb64u(keys["public"]))
raw = unb64u(sig)
try:
    pub.verify(encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big")), f"{head}.{body}".encode(), ec.ECDSA(hashes.SHA256()))
    check(True, "the signature verifies with the public key")
except Exception as e:
    check(False, f"the signature verifies ({e})")
# A second message to the same phone uses new keys and salt.
second = run({"send": [{"endpoint": "https://fcm.googleapis.com/fcm/send/abc123", "p256dh": b64u(phone_pub), "auth": b64u(auth), "payload": msg}]})
check(second["sent"][0]["body"][:22] != first["body"][:22], "every message has its own salt")
bad = run({"bad": {"vapid": {"subject": "ftp://x"}, "messages": [{}]}})["bad"]
check(bad["status"] == 400, "a bad subject is refused")
print("push relay: ok" if ok else "push relay: FAILED")
sys.exit(0 if ok else 1)
