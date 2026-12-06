type FakeState = {
  userId?: string;
  failAt?: string;
  calls: string[];
  deleted: Set<string>;
  authDeleted: boolean;
  queryResults?: Record<string, { data: unknown; error: unknown }>;
  creditsConsumed?: number;
  // Quante righe ha ricevuto ogni lettura (dopo filtri, limit e tetto), in ordine.
  rowsRead?: { table: string; n: number }[];
};

// Il tetto di PostgREST (max-rows di Supabase): una lettura senza limit, o con un
// limit piu' alto, si ferma qui senza dire niente.
const MAX_ROWS = 1000;

const state = (): FakeState => (globalThis as any).__operationState;

class Query implements PromiseLike<any> {
  table: string;
  action = "select";
  // eq e in filtrano le righe dei dati finti, ma solo sulle colonne che la riga ha.
  filters: ((row: Record<string, unknown>) => boolean)[] = [];
  limitTo = Infinity;
  constructor(table: string) {
    this.table = table;
  }
  select() {
    return this;
  }
  maybeSingle() {
    return Promise.resolve({ data: null, error: null });
  }
  order(column?: string) {
    if (this.table === "tgram_cancellazioni_da_finire") state().calls.push(`order:${this.table}:${column}`);
    return this;
  }
  limit(n: number) {
    if (this.table === "tgram_cancellazioni_da_finire") state().calls.push(`limit:${this.table}:${n}`);
    this.limitTo = n;
    return this;
  }
  in(column: string, values: unknown[]) {
    this.filters.push((row) => row[column] === undefined || values.includes(row[column]));
    return this;
  }
  upsert(values?: unknown) {
    if (values !== undefined) {
      this.action = "upsert";
      state().calls.push(`values:${this.table}:${JSON.stringify(values)}`);
    }
    return this;
  }
  update(values: unknown) {
    this.action = "update";
    state().calls.push(`values:${this.table}:${JSON.stringify(values)}`);
    return this;
  }
  delete() {
    this.action = "delete";
    return this;
  }
  eq(column: string, value: string) {
    if (column === "user_id" || column === "id") {
      state().calls.push(`filter:${this.table}:${column}:${value}`);
    }
    this.filters.push((row) => row[column] === undefined || row[column] === value);
    return this;
  }
  then(
    resolve: (value: any) => unknown,
    reject?: (reason: unknown) => unknown,
  ) {
    const s = state();
    const key = `${this.action}:${this.table}`;
    s.calls.push(key);
    if (s.failAt === key || s.failAt === `${this.action}:${this.table}`) {
      return Promise.reject(new Error("simulated query failure")).then(
        resolve,
        reject,
      );
    }
    if (this.action === "delete") s.deleted.add(this.table);
    let result = s.queryResults?.[this.table] ?? { data: null, error: null };
    if (this.action === "select" && Array.isArray(result.data)) {
      const data = result.data
        .filter((row) => this.filters.every((f) => f(row)))
        .slice(0, Math.min(this.limitTo, MAX_ROWS));
      (s.rowsRead ??= []).push({ table: this.table, n: data.length });
      result = { ...result, data };
    }
    return Promise.resolve({ ...result, count: 1 }).then(resolve, reject);
  }
}

export function createClient() {
  return {
    from: (table: string) => new Query(table),
    auth: {
      getUser: async (token: string) =>
        state().failAt === "auth:getUser:down"
          ? { data: { user: null }, error: { status: 503, message: "upstream unavailable" } }
          : state().failAt === "auth:getUser:missing"
          ? {
            data: { user: null },
            error: { status: 403, code: "user_not_found", message: "User from sub claim in JWT does not exist" },
          }
          : token === "valid" && state().userId && !state().authDeleted
          ? { data: { user: { id: state().userId } }, error: null }
          : { data: { user: null }, error: { message: "invalid" } },
      admin: {
        deleteUser: async (id: string) => {
          state().calls.push(`auth:delete:${id}`);
          if (state().failAt === "auth:delete") {
            return {
              error: { message: "simulated failure" },
            };
          }
          if (state().failAt === "auth:delete:missing") {
            return {
              error: { message: "User not found", status: 404, code: "user_not_found" },
            };
          }
          state().authDeleted = true;
          return { error: null };
        },
      },
    },
    rpc: async (name: string, args: unknown) => {
      state().calls.push(`rpc:${name}:${JSON.stringify(args)}`);
      const s = state() as any;
      const results = s.rpcResults ?? {};
      // Un risultato puo' essere una funzione degli argomenti (una ricevuta finta).
      const entry = results[name] ?? { data: null, error: null };
      const result = typeof entry === "function" ? entry(args) : entry;
      if (name === "consume_ai_credit" && !result.error && result.data) {
        s.creditsConsumed = (s.creditsConsumed ?? 0) + 1;
      }
      if (name === "refund_ai_credit" && !result.error) {
        s.creditsConsumed = Math.max(0, (s.creditsConsumed ?? 0) - 1);
      }
      return result;
    },
  };
}
