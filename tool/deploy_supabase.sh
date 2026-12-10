#!/usr/bin/env bash
# Porta su un progetto Supabase (DEV o PROD) le migrazioni e le Edge Functions
# del branch su cui sei, in un comando solo.
#
# Uso:  tool/deploy_supabase.sh <project-ref> [--prima-le-funzioni]
#
# Cosa fa, in ordine, fermandosi al primo problema:
#   1. controlla che il repo sia pulito e allineato con origin;
#   2. controlla che sul progetto ci siano tutti i segreti che le funzioni
#      leggono (nomi presi dal codice, non da una lista a mano);
#   3. mostra le migrazioni che mancano e chiede di riscrivere il project ref;
#   4. applica le migrazioni (supabase db push);
#   5. fa il deploy di tutte le funzioni (verify_jwt da supabase/config.toml).
# Con --prima-le-funzioni il 5 viene prima del 4: serve quando una migrazione
# toglie qualcosa che le funzioni vecchie usano ancora (es. pulizia_schema).
#
# Non fa: i segreti nuovi (supabase secrets set) e il Vault, che si fanno una
# volta per progetto. Non legge né stampa i valori dei segreti.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Segreti letti dalle funzioni che possono mancare: hanno un valore di riserva.
OPZIONALI="OPEN_METEO_API_KEY TGA_SERVER_URL"

errore() { echo "✗ $*" >&2; exit 1; }
passo() { echo; echo "▸ $*"; }

REF="${1:-}"
PRIMA_FUNZIONI=0
[[ "${2:-}" == "--prima-le-funzioni" ]] && PRIMA_FUNZIONI=1
[[ -n "$REF" && "$REF" != -* ]] || errore "Uso: tool/deploy_supabase.sh <project-ref> [--prima-le-funzioni]"
command -v supabase >/dev/null || errore "Manca la CLI supabase."

passo "Repo"
RAMO="$(git rev-parse --abbrev-ref HEAD)"
[[ -z "$(git status --porcelain)" ]] || errore "Ci sono modifiche non committate: il deploy deve corrispondere a un commit."
git fetch -q origin "$RAMO"
[[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$RAMO")" ]] \
  || errore "$RAMO non è allineato con origin/$RAMO (git pull?)."
echo "  $RAMO @ $(git rev-parse --short HEAD)"

passo "Segreti delle funzioni su $REF"
richiesti="$(grep -rhoE 'Deno\.env\.get\("[A-Z_]+"\)' supabase/functions \
    --include='*.ts' --exclude-dir=test --exclude-dir=tests \
  | sed -E 's/.*"([A-Z_]+)".*/\1/' | sort -u \
  | grep -vE '^SUPABASE_' || true)"
# Dalla tabella della CLI solo la prima colonna, e solo i nomi veri.
presenti="$(supabase secrets list --project-ref "$REF" \
  | awk -F'|' '{gsub(/[ \t]/,"",$1)} $1 ~ /^[A-Z][A-Z0-9_]*$/ && $1 != "NAME" {print $1}')"
mancanti=""
for nome in $richiesti; do
  [[ " $OPZIONALI " == *" $nome "* ]] && continue
  grep -qx "$nome" <<<"$presenti" || mancanti="$mancanti $nome"
done
[[ -z "$mancanti" ]] || errore "Mancano i segreti:$mancanti (supabase secrets set --project-ref $REF NOME=valore)."
echo "  tutti presenti: $(echo $richiesti | tr '\n' ' ')"

passo "Migrazioni"
supabase link --project-ref "$REF" >/dev/null
supabase db push --dry-run

echo
read -r -p "Per confermare riscrivi il project ref ($REF): " conferma
[[ "$conferma" == "$REF" ]] || errore "Non coincide: niente è stato cambiato."

migrazioni() { passo "Applico le migrazioni"; supabase db push; }
funzioni() { passo "Deploy delle funzioni"; supabase functions deploy --project-ref "$REF"; }
if (( PRIMA_FUNZIONI )); then funzioni; migrazioni; else migrazioni; funzioni; fi

passo "Fatto"
supabase migration list
supabase functions list --project-ref "$REF"
