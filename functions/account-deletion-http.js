const { DeletionAuthenticationError } = require("./account-deletion");

function createAccountDeletionRequestHandler(service) {
  return async (request, response) => {
    response.set("Cache-Control", "no-store");

    if (request.method !== "POST") {
      response.set("Allow", "POST").status(405).json({ error: "method_not_allowed" });
      return;
    }

    try {
      const jobId = await service.request(request.get("authorization"));
      response.status(202).json({ job_id: jobId, status: "accepted" });
    } catch (error) {
      if (error instanceof DeletionAuthenticationError) {
        response.status(401).json({ error: "fresh_phone_authentication_required" });
        return;
      }

      response.status(503).json({ error: "deletion_request_unavailable" });
    }
  };
}

module.exports = { createAccountDeletionRequestHandler };
