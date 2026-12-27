#!/usr/bin/env bash
# Porta su un progetto Supabase (DEV o PROD) le migrazioni e le Edge Functions
# del branch su cui sei, in un comando solo.
#
# Uso:  tool/deploy_supabase.sh <project-ref> [--prima-le-funzioni] [--si]
#
# Cosa fa, in ordine, fermandosi al primo problema:
#   1. controlla che il repo sia pulito e allineato con origin;
#   2. controlla che sul progetto ci siano tutti i segreti che le funzioni
#      leggono (nomi presi dal codice, non da una lista a mano);
#   3. mostra le migrazioni che mancano e chiede di riscrivere il project ref;
#   4. applica le migrazioni (supabase db push);
#   5. fa il deploy di tutte le funzioni (verify_jwt da supabase/config.toml).
# Il 5 viene prima del 4 quando una migrazione da applicare contiene la riga
# `-- deploy: prima-le-funzioni` (toglie qualcosa che le funzioni vecchie
# usano ancora, es. pulizia_schema), o con --prima-le-funzioni.
# --si salta la domanda di conferma: lo usa la GitHub Action supabase_deploy.
#
# Non fa: i segreti nuovi (supabase secrets set) e il Vault, che si fanno una
# volta per progetto. Non legge né stampa i valori dei segreti.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Segreti letti dalle funzioni che possono mancare: hanno un valore di riserva
# o la funzione ne fa a meno. TGA_SERVER_KEY: senza, la cancellazione degli
# eventi su tgram resta in coda e il cron la riprova ogni notte.
OPZIONALI="OPEN_METEO_API_KEY TGA_SERVER_URL TGA_SERVER_KEY"

errore() { echo "✗ $*" >&2; exit 1; }
passo() { echo; echo "▸ $*"; }

REF="${1:-}"
[[ -n "$REF" && "$REF" != -* ]] || errore "Uso: tool/deploy_supabase.sh <project-ref> [--prima-le-funzioni] [--si]"
shift
PRIMA_FUNZIONI=0
SENZA_DOMANDE=0
for opzione in "$@"; do
  case "$opzione" in
    --prima-le-funzioni) PRIMA_FUNZIONI=1 ;;
    --si) SENZA_DOMANDE=1 ;;
    *) errore "Opzione sconosciuta: $opzione" ;;
  esac
done
command -v supabase >/dev/null || errore "Manca la CLI supabase."

# La CLI v3 sceglie il progetto con --remote=<ref> (senza, db push e
# migration list vanno sul database locale); la v2 con link + --linked per il
# database e --project-ref per funzioni e segreti.
MAGGIORE="$(supabase --version 2>/dev/null | grep -oE '^[0-9]+' | head -1 || true)"
[[ -n "$MAGGIORE" ]] || errore "Non riesco a leggere la versione della CLI supabase."
if (( MAGGIORE >= 3 )); then
  DB=(--remote="$REF")
  PROGETTO=(--remote="$REF")
else
  DB=(--linked)
  PROGETTO=(--project-ref "$REF")
fi

passo "Repo"
RAMO="$(git rev-parse --abbrev-ref HEAD)"
[[ -z "$(git status --porcelain)" ]] || errore "Ci sono modifiche non committate: il deploy deve corrispondere a un commit."
git fetch -q origin "$RAMO"
[[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$RAMO")" ]] \
  || errore "$RAMO non è allineato con origin/$RAMO (git pull?)."
echo "  $RAMO @ $(git rev-parse --short HEAD), CLI supabase $MAGGIORE.x"

passo "Segreti delle funzioni su $REF"
richiesti="$(grep -rhoE 'Deno\.env\.get\("[A-Z_]+"\)' supabase/functions \
    --include='*.ts' --exclude-dir=test --exclude-dir=tests \
  | sed -E 's/.*"([A-Z_]+)".*/\1/' | sort -u \
  | grep -vE '^SUPABASE_' || true)"
# Dalla tabella della CLI solo la prima colonna, e solo i nomi veri.
presenti="$(supabase secrets list "${PROGETTO[@]}" \
  | awk -F'|' '{gsub(/[ \t]/,"",$1)} $1 ~ /^[A-Z][A-Z0-9_]*$/ && $1 != "NAME" {print $1}')"
mancanti=""
facoltativi_mancanti=""
for nome in $richiesti; do
  grep -qx "$nome" <<<"$presenti" && continue
  if [[ " $OPZIONALI " == *" $nome "* ]]; then
    facoltativi_mancanti="$facoltativi_mancanti $nome"
  else
    mancanti="$mancanti $nome"
  fi
done
[[ -z "$mancanti" ]] \
  || errore "Mancano i segreti:$mancanti (supabase secrets set ${PROGETTO[*]} NOME=valore)."
echo "  ci sono tutti quelli obbligatori"
[[ -z "$facoltativi_mancanti" ]] || echo "  ⚠ mancano, ma non sono obbligatori:$facoltativi_mancanti"

passo "Migrazioni da applicare"
(( MAGGIORE >= 3 )) || supabase link --project-ref "$REF" >/dev/null
# 2>&1 serve a leggere i nomi dei file anche se la CLI li scrive su stderr; se
# l'anteprima fallisce, il suo output va mostrato prima di uscire, altrimenti
# set -e chiude lo script senza dire perché.
anteprima="$(supabase db push "${DB[@]}" --dry-run 2>&1)" || {
  echo "$anteprima" >&2
  errore "Anteprima delle migrazioni fallita: niente è stato cambiato."
}
echo "$anteprima"
for file in $(grep -oE '[0-9]{14}_[A-Za-z0-9_]+\.sql' <<<"$anteprima" | sort -u); do
  if grep -q -- '-- deploy: prima-le-funzioni' "supabase/migrations/$file"; then
    echo "  $file chiede prima le funzioni."
    PRIMA_FUNZIONI=1
  fi
done

if (( ! SENZA_DOMANDE )); then
  echo
  read -r -p "Per confermare riscrivi il project ref ($REF): " conferma
  [[ "$conferma" == "$REF" ]] || errore "Non coincide: niente è stato cambiato."
fi

# --yes: la conferma c'è già stata sopra (la v3 la chiede per ogni modifica).
migrazioni() { passo "Applico le migrazioni"; supabase db push "${DB[@]}" --yes; }
funzioni() { passo "Deploy delle funzioni"; supabase functions deploy "${PROGETTO[@]}" --yes; }
if (( PRIMA_FUNZIONI )); then funzioni; migrazioni; else migrazioni; funzioni; fi

passo "Fatto"
supabase migration list "${DB[@]}"
supabase functions list "${PROGETTO[@]}"
