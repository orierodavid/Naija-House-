import { signPaystackPayload, verifyPaystackSignature } from "./paystack-signature.ts";
function assert(value: boolean, message: string) {
  if (!value) throw new Error(message);
}
const secret = "whsec_stage08_test_secret_only";
Deno.test("Paystack timestamped signature validates exact raw body", async () => {
  const body = new TextEncoder().encode('{"event":"charge.success","data":{"amount":5000}}');
  const timestamp = "1767000000";
  const signature = await signPaystackPayload(secret, timestamp, body);
  const header = "t=" + timestamp + ",v1=whk_test:" + signature;
  assert(await verifyPaystackSignature(body, header, secret, Number(timestamp)), "valid signature rejected");
});
Deno.test("Paystack signature accepts any matching v1 during secret rotation", async () => {
  const body = new TextEncoder().encode('{"event":"refund.processed"}');
  const timestamp = "1767000000";
  const signature = await signPaystackPayload(secret, timestamp, body);
  const header = "t=" + timestamp + ",v1=whk_old:" + "0".repeat(128) + ",v1=whk_new:" + signature;
  assert(await verifyPaystackSignature(body, header, secret, Number(timestamp)), "rotated matching signature rejected");
});
Deno.test("Paystack signature rejects changed raw body", async () => {
  const body = new TextEncoder().encode('{"event":"charge.success"}');
  const changed = new TextEncoder().encode('{"event":"charge.failed"}');
  const timestamp = "1767000000";
  const signature = await signPaystackPayload(secret, timestamp, body);
  const header = "t=" + timestamp + ",v1=whk_test:" + signature;
  assert(!(await verifyPaystackSignature(changed, header, secret, Number(timestamp))), "modified payload accepted");
});
Deno.test("Paystack signature rejects stale timestamp and malformed header", async () => {
  const body = new TextEncoder().encode("{}");
  const timestamp = "1767000000";
  const signature = await signPaystackPayload(secret, timestamp, body);
  const header = "t=" + timestamp + ",v1=whk_test:" + signature;
  assert(!(await verifyPaystackSignature(body, header, secret, Number(timestamp) + 301)), "stale signature accepted");
  assert(!(await verifyPaystackSignature(body, "t=bad,v1=broken", secret, Number(timestamp))), "malformed header accepted");
});
