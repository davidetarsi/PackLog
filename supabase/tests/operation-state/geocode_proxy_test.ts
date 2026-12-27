// geocode-proxy: il tetto giornaliero (200 ricerche) sta in usage_counters,
// kind 'geocode', come gli altri limiti d'uso.
import { rpcChiamate } from "./ricevute.ts";
import { assertEquals } from "./support.ts";

const state: any = {
  userId: "owner-1",
  calls: [],
  deleted: new Set(),
  authDeleted: false,
  rpcResults: { increment_usage: { data: false, error: null } },
};
(globalThis as any).__operationState = state;
for (
  const [key, value] of Object.entries({
    SUPABASE_URL: "http://fake.invalid",
    SUPABASE_SERVICE_ROLE_KEY: "fake-service-key",
    GEOAPIFY_KEY: "fake-geo-key",
  })
) {
  (Deno as any).env.set(key, value);
}
let handler: (request: Request) => Promise<Response>;
(Deno as any).serve = (fn: typeof handler) => {
  handler = fn;
};
await import("../../functions/geocode-proxy/index.ts");

Deno.test("tetto del geocoding: increment_usage con kind geocode, 200 al giorno", async () => {
  state.calls = [];
  const response = await handler(
    new Request("http://local/geocode-proxy?text=Lisbona&lang=it", {
      headers: { Authorization: "Bearer valid" },
    }),
  );
  assertEquals(response.status, 429);
  assertEquals(rpcChiamate(state), ["increment_usage"]);
  const args = JSON.parse(state.calls.find((c: string) => c.startsWith("rpc:")).slice("rpc:increment_usage:".length));
  assertEquals([args.p_user_id, args.p_kind, args.p_cap, args.p_window_minutes], ["owner-1", "geocode", 200, 1440]);
});
