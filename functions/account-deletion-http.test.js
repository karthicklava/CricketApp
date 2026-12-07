const { test } = require("node:test");
const assert = require("node:assert/strict");
const { DeletionAuthenticationError } = require("./account-deletion");
const httpHandlers = require("./account-deletion-http");
const { createAccountDeletionRequestHandler } = httpHandlers;

test("does not expose a public worker trigger", () => {
  assert.equal(httpHandlers.createAccountDeletionWorkerHandler, undefined);
});

async function call(service, method = "POST") {
  const output = { headers: {} };
  await createAccountDeletionRequestHandler(service)(
    { method, body: { uid: "someone-else" }, get: name => {
      assert.equal(name, "authorization");
      return "Bearer example";
    } },
    {
      set(name, value) { output.headers[name] = value; return this; },
      status(code) { output.status = code; return this; },
      json(body) { output.body = body; return this; },
    },
  );
  return output;
}

test("uses only the Authorization header and reports the request as accepted", async () => {
  const output = await call({
    request: async authorization => {
      assert.equal(authorization, "Bearer example");
      return "job-id";
    },
  });
  assert.deepEqual(output, {
    status: 202,
    headers: { "Cache-Control": "no-store" },
    body: { job_id: "job-id", status: "accepted" },
  });
});

test("rejects other methods and does not expose backend errors", async () => {
  assert.equal((await call({ request: () => assert.fail("GET must not queue") }, "GET")).status, 405);
  assert.equal((await call({ request: () => { throw new DeletionAuthenticationError(); } })).status, 401);
  const output = await call({ request: () => { throw new Error("database details"); } });
  assert.equal(output.status, 503);
  assert.deepEqual(output.body, { error: "deletion_request_unavailable" });
});
