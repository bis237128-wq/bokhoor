import assert from "node:assert/strict";
import { test } from "node:test";
import {
  decryptAuthState,
  encryptAuthState,
  formatWelcomeMessage,
  normalizePhone,
  shouldDisplayQr,
} from "./index.js";

const encryptionKey = Buffer.alloc(32, 7);

test("normalizes Egyptian numbers and accepts international E.164 numbers", () => {
  assert.equal(normalizePhone("01012345678"), "201012345678");
  assert.equal(normalizePhone("+20 101 234 5678"), "201012345678");
  assert.equal(normalizePhone("+971 50 123 4567"), "971501234567");
  assert.equal(normalizePhone("123"), null);
});

test("can suppress QR output for the local startup script", () => {
  assert.equal(shouldDisplayQr("false"), false);
  assert.equal(shouldDisplayQr("true"), true);
});

test("encrypted session state round-trips Buffers and rejects tampering", () => {
  const state = { creds: { key: Buffer.from([1, 2, 3]) }, keys: {} };
  const encrypted = encryptAuthState(state, encryptionKey);
  const [iv, authTag, ciphertext] = encrypted.split(".");
  const changedAuthTag = `${authTag[0] === "A" ? "B" : "A"}${authTag.slice(1)}`;

  assert.deepEqual(decryptAuthState(encrypted, encryptionKey), state);
  assert.throws(() => decryptAuthState(`${iv}.${changedAuthTag}.${ciphertext}`, encryptionKey));
});

test("formats a customer welcome with order details", () => {
  const message = formatWelcomeMessage({
    name: "عميل",
    phone: "01012345678",
    order_id: "BKH-1234567890-ABCDE",
    total: 250,
    items: [{ name: "بخور", variant: "عود", quantity: 2, subtotal: 250 }],
  });

  assert.match(message, /متجر بخور الشيخ/);
  assert.match(message, /BKH-1234567890-ABCDE/);
  assert.match(message, /بخور/);
  assert.match(message, /250/);
  assert.throws(() => formatWelcomeMessage({
    name: "عميل",
    order_id: "BKH-1234567890-ABCDE",
    total: 251,
    items: [{ name: "بخور", quantity: 2, subtotal: 250 }],
  }), /does not match/);
});
