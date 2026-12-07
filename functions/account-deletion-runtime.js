function createSupabaseRpc({ fetchImpl = fetch, url, serviceRoleKey }) {
  if (!url || !serviceRoleKey) {
    throw new Error("Account deletion Supabase configuration is missing");
  }
  const endpoint = new URL("/rest/v1/rpc/", url);

  return async (name, args) => {
    const response = await fetchImpl(new URL(name, endpoint), {
      method: "POST",
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args),
    });
    if (!response.ok) {
      throw new Error(`Account deletion database request failed (${response.status})`);
    }
    return response.json();
  };
}

module.exports = { createSupabaseRpc };
