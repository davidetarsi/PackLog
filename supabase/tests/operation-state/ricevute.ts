// Ricevute finte di ai_operations per le prove degli handler: stesse risposte
// di ai_operation_begin / _finish / _fail (le regole vere sono provate su
// Postgres in supabase/tests/db).
export type Ricevuta = {
  hash: string;
  kind: string;
  status: "running" | "succeeded" | "failed";
  attempt: number;
  result?: unknown;
};

export function ricevuteFinte(state: any) {
  const ricevute = new Map<string, Ricevuta>();
  state.rpcResults.ai_operation_begin = (a: any) => {
    const r = ricevute.get(a.p_operation_id);
    if (!r) {
      ricevute.set(a.p_operation_id, { hash: a.p_request_hash, kind: a.p_kind, status: "running", attempt: 1 });
      state.creditsConsumed = (state.creditsConsumed ?? 0) + 1;
      return { data: { state: "started", attempt: 1 }, error: null };
    }
    if (r.hash !== a.p_request_hash || r.kind !== a.p_kind) return { data: { state: "conflict" }, error: null };
    if (r.status === "succeeded") return { data: { state: "done", result: r.result }, error: null };
    if (r.status === "running") return { data: { state: "busy" }, error: null };
    r.status = "running";
    r.attempt++;
    state.creditsConsumed = (state.creditsConsumed ?? 0) + 1;
    return { data: { state: "started", attempt: r.attempt }, error: null };
  };
  state.rpcResults.ai_operation_finish = (a: any) => {
    const r = ricevute.get(a.p_operation_id);
    if (!r || r.status !== "running" || r.attempt !== a.p_attempt) return { data: false, error: null };
    r.status = "succeeded";
    r.result = a.p_result;
    return { data: true, error: null };
  };
  state.rpcResults.ai_operation_fail = (a: any) => {
    const r = ricevute.get(a.p_operation_id);
    if (!r || r.status !== "running" || r.attempt !== a.p_attempt) return { data: false, error: null };
    r.status = "failed";
    state.creditsConsumed = Math.max(0, (state.creditsConsumed ?? 0) - 1);
    return { data: true, error: null };
  };
  return ricevute;
}

export const rpcChiamate = (state: any) =>
  state.calls.filter((c: string) => c.startsWith("rpc:")).map((c: string) => c.split(":")[1]);
