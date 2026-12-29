#!/usr/bin/env bash
# Teste les scripts shell de .github/workflows/kamal-deploy.yml, sans GitHub Actions.
#
# Chaque cas extrait le `run:` d'une étape tel qu'il est écrit dans le workflow, le lance
# comme Actions (bash -eo pipefail) avec un environnement choisi, puis vérifie le code de
# sortie et le message attendu : un refus ne compte que s'il a lieu pour la bonne raison.
#
# Tout tourne dans un dossier temporaire, HOME compris : ~/.ssh n'est jamais touché.
# Seul accès réseau : le téléchargement du zip bws (cas « empreinte fausse »).
#
#   test/steps.sh [chemin/du/workflow.yml]
set -uo pipefail

WORKFLOW="${1:-$(dirname "$0")/../.github/workflows/kamal-deploy.yml}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

passed=0
failed=0

# Script `run:` de l'étape nommée $1 (ou dont le nom commence par $1 s'il finit par « … »).
step_script() {
  ruby -E UTF-8:UTF-8 "$(dirname "$0")/step_script.rb" "$WORKFLOW" "$1"
}

# cas <titre> <étape> <ok | refus> <texte attendu dans la sortie, ou vide> [VAR=valeur…]
#
# Réglages facultatifs, en variables devant l'appel :
#   BEFORE  commandes lancées dans le dossier du projet avant l'étape
#   AFTER   commandes ajoutées à la fin du script de l'étape
#   EXACT   sortie attendue mot pour mot, lignes jointes par des espaces
#   CODE    code de sortie attendu (avec refus)
#   CHECK   commandes lancées après l'étape, qui doivent réussir ($dir = dossier du cas)
#   EXTRA_PATH  dossier ajouté en tête du PATH
cas() {
  local title="$1" name="$2" want="$3" expect="$4"
  shift 4
  local dir="$WORK/case" out="$WORK/out" script why=""
  rm -rf "$dir" && mkdir -p "$dir/home" "$dir/tmp" "$dir/repo"
  : > "$dir/github_output"

  if ! script="$(step_script "$name" 2> "$out")"; then
    why="$(cat "$out")"
    : > "$out"
  else
    (
      cd "$dir/repo" || exit 99
      eval "${BEFORE:-}"
      # Ce qu'Actions fournit au minimum, puis les variables du cas.
      env -i PATH="${EXTRA_PATH:+$EXTRA_PATH:}$PATH" HOME="$dir/home" RUNNER_TEMP="$dir/tmp" \
        GITHUB_OUTPUT="$dir/github_output" "$@" \
        bash --noprofile --norc -eo pipefail -c "$script"$'\n'"${AFTER:-}"
    ) > "$out" 2>&1
    local code=$?
    if [ "$want" = ok ] && [ "$code" -ne 0 ]; then
      why="code $code, réussite attendue"
    elif [ "$want" = refus ] && [ "$code" -eq 0 ]; then
      why="réussite, refus attendu"
    elif [ -n "${CODE:-}" ] && [ "$code" -ne "$CODE" ]; then
      why="code $code, $CODE attendu"
    elif [ -n "$expect" ] && ! grep -qF -- "$expect" "$out"; then
      why="sortie sans « $expect »"
    elif [ -n "${EXACT:-}" ] && [ "$(tr '\n' ' ' < "$out" | sed 's/ $//')" != "$EXACT" ]; then
      why="sortie « $(tr '\n' ' ' < "$out") », attendu « $EXACT »"
    elif [ -n "${CHECK:-}" ] && ! (eval "$CHECK") >> "$out" 2>&1; then
      why="vérification après l'étape : $CHECK"
    fi
  fi

  if [ -z "$why" ]; then
    passed=$((passed + 1))
    echo "ok    $title"
  else
    failed=$((failed + 1))
    echo "ÉCHEC $title"
    echo "      $why"
    sed 's/^/      | /' "$out" | tail -n 15
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error title=test/steps.sh::$title : $why"; fi
  fi
}

# --- Vérifier les secrets ---------------------------------------------------------------

cas "secrets : clé SSH absente → refus" "Vérifier les secrets" refus "SSH_PRIVATE_KEY vide" \
  USE_BWS=false HAS_SSH_PRIVATE_KEY=false HAS_BWS_ACCESS_TOKEN=false

cas "secrets : bws: true sans jeton → refus" "Vérifier les secrets" refus "BWS_ACCESS_TOKEN vide" \
  USE_BWS=true HAS_SSH_PRIVATE_KEY=true HAS_BWS_ACCESS_TOKEN=false

cas "secrets : bws: false sans jeton → accepté" "Vérifier les secrets" ok "" \
  USE_BWS=false HAS_SSH_PRIVATE_KEY=true HAS_BWS_ACCESS_TOKEN=false

cas "secrets : bws: true avec jeton → accepté" "Vérifier les secrets" ok "" \
  USE_BWS=true HAS_SSH_PRIVATE_KEY=true HAS_BWS_ACCESS_TOKEN=true

# --- Résoudre la version de kamal -------------------------------------------------------

BEFORE='mkdir .kamal && echo 9.9.9 > .kamal/version' \
CHECK='grep -qx version=2.0.0 "$dir/github_output"' \
cas "version kamal : l'input passe avant .kamal/version" "Résoudre la version de kamal" ok "kamal 2.0.0" \
  KAMAL_VERSION_INPUT=2.0.0

BEFORE="mkdir .kamal && printf ' 2.12.0 \n\n' > .kamal/version" \
CHECK='grep -qx version=2.12.0 "$dir/github_output"' \
cas "version kamal : .kamal/version, espaces retirés" "Résoudre la version de kamal" ok "kamal 2.12.0" \
  KAMAL_VERSION_INPUT=

cas "version kamal : ni input ni .kamal/version → refus" "Résoudre la version de kamal" refus \
  ".kamal/version absent" KAMAL_VERSION_INPUT=

# --- Installer bws ----------------------------------------------------------------------

CHECK='[ ! -e "$dir/tmp/bws.zip" ]' \
cas "bws : version inconnue sans empreinte → refus avant téléchargement" "Installer bws" refus \
  "empreinte inconnue pour bws 0.0.1" BWS_VERSION=0.0.1 BWS_SHA256=

CHECK='[ ! -e "$dir/tmp/bws" ]' \
cas "bws : empreinte fausse → refus, rien d'extrait" "Installer bws" refus "FAILED" \
  BWS_VERSION=1.0.0 BWS_SHA256=0000000000000000000000000000000000000000000000000000000000000000

# --- Connexion SSH ----------------------------------------------------------------------

CHECK='[ ! -e "$dir/home/.ssh" ]' \
cas "ssh : serveur inconnu sans clé d'hôte → refus, ~/.ssh non créé" "Connexion SSH" refus \
  "clé d'hôte inconnue pour inconnu.invalid" \
  SERVER_ADDR=inconnu.invalid SERVER_HOST_KEY= SSH_PRIVATE_KEY=x

# Une paire de clés jetable sert de clé privée et de clé d'hôte.
ssh-keygen -q -t ed25519 -N '' -C test -f "$WORK/id" >/dev/null
host_key="$(cut -d' ' -f1-2 "$WORK/id.pub")"

# known_hosts : une seule ligne, hachée, qui ne donne pas le nom de l'hôte en clair.
AFTER='ssh-agent -k >/dev/null' \
CHECK='kh="$dir/home/.ssh/known_hosts"
  [ "$(grep -c . "$kh")" -eq 1 ] && grep -q "^|1|" "$kh" && ! grep -q exemple.invalid "$kh" \
  && ssh-keygen -F exemple.invalid -f "$kh" >/dev/null \
  && grep -qx "  StrictHostKeyChecking yes" "$dir/home/.ssh/config"' \
cas "ssh : clé d'hôte fournie → known_hosts haché, StrictHostKeyChecking yes" "Connexion SSH" ok "" \
  SERVER_ADDR=exemple.invalid SERVER_HOST_KEY="$host_key" SSH_PRIVATE_KEY="$(cat "$WORK/id")"

AFTER='ssh-agent -k >/dev/null' \
CHECK='ssh-keygen -F netcup1.lesnarbonne.fr -f "$dir/home/.ssh/known_hosts" >/dev/null' \
cas "ssh : netcup1 sans input → clé connue du workflow" "Connexion SSH" ok "" \
  SERVER_ADDR=netcup1.lesnarbonne.fr SERVER_HOST_KEY= SSH_PRIVATE_KEY="$(cat "$WORK/id")"

# --- Commande kamal ---------------------------------------------------------------------

# Un faux kamal qui affiche chaque argument entre crochets.
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\nprintf "[%%s]\\n" "$@"\n' > "$WORK/bin/kamal"
chmod +x "$WORK/bin/kamal"

EXTRA_PATH="$WORK/bin" EXACT="[deploy]" \
cas "kamal : deploy sans destination" "kamal …" ok "" \
  DEPLOY_COMMAND=deploy DEPLOY_DESTINATION=

EXTRA_PATH="$WORK/bin" EXACT="[build] [push] [-c] [config/deploy.yml] [-d] [review]" \
cas "kamal : commande en plusieurs mots + destination" "kamal …" ok "" \
  DEPLOY_COMMAND="build push -c config/deploy.yml" DEPLOY_DESTINATION=review

# shellcheck disable=SC2016 # le $( ) doit rester littéral
EXTRA_PATH="$WORK/bin" EXACT='[deploy] [$(touch] [pwned)] [*]' CHECK='[ ! -e "$dir/repo/pwned" ]' \
cas "kamal : la commande n'est pas interprétée par le shell" "kamal …" ok "" \
  DEPLOY_COMMAND='deploy $(touch pwned) *' DEPLOY_DESTINATION=

# --- Nouvel essai après une collision de docker pull ------------------------------------

# Un faux kamal qui compte ses appels, note ses arguments, et échoue sur ses FAIL_TIMES
# premiers appels avec le message FAIL_MESSAGE (sur stderr, comme sshkit). Avec FAIL_TIMES=0,
# il réussit en affichant quand même FAIL_MESSAGE.
mkdir -p "$WORK/bin-echec"
cat > "$WORK/bin-echec/kamal" <<'EOF'
#!/usr/bin/env bash
n=$(( $(cat "$KAMAL_CALLS" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$KAMAL_CALLS"
echo "appel $n : $*"
if [ "$n" -le "${FAIL_TIMES:-0}" ]; then
  echo "  ERROR (SSHKit::Command::Failed): Exception while executing on host h: docker exit status: 1" >&2
  echo "docker stderr: $FAIL_MESSAGE" >&2
  exit 3
fi
if [ -n "${FAIL_MESSAGE:-}" ]; then echo "$FAIL_MESSAGE"; fi
EOF
chmod +x "$WORK/bin-echec/kamal"

collision='failed commit on ref "layer-sha256:835b": commit failed: rename ingest/x/data blobs/sha256/835b: no such file or directory'
calls="$WORK/case/calls"

EXTRA_PATH="$WORK/bin-echec" CHECK='[ "$(cat "$dir/calls")" = 2 ]' \
cas "kamal : collision de pull → un nouvel essai, réussi" "kamal …" ok \
  "appel 2 : deploy -d review --skip-push" \
  DEPLOY_COMMAND=deploy DEPLOY_DESTINATION=review KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=1 FAIL_MESSAGE="$collision"

EXTRA_PATH="$WORK/bin-echec" CHECK='[ "$(cat "$dir/calls")" = 2 ]' \
cas "kamal : redeploy aussi" "kamal …" ok "appel 2 : redeploy --skip-push" \
  DEPLOY_COMMAND=redeploy DEPLOY_DESTINATION= KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=1 FAIL_MESSAGE="$collision"

EXTRA_PATH="$WORK/bin-echec" CODE=3 CHECK='[ "$(cat "$dir/calls")" = 2 ]' \
cas "kamal : collision deux fois → échec, pas de troisième essai" "kamal …" refus \
  "nouvel essai dans 0 s" \
  DEPLOY_COMMAND=deploy DEPLOY_DESTINATION= KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=5 FAIL_MESSAGE="$collision"

# Le code de sortie de kamal est gardé : 3, pas le 1 d'un grep ou d'un tee.
EXTRA_PATH="$WORK/bin-echec" CODE=3 CHECK='[ "$(cat "$dir/calls")" = 1 ] && ! grep -q "nouvel essai" "$out"' \
cas "kamal : autre erreur → pas de nouvel essai" "kamal …" refus "healthcheck" \
  DEPLOY_COMMAND=deploy DEPLOY_DESTINATION= KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=1 FAIL_MESSAGE="target failed to become healthy (healthcheck)"

EXTRA_PATH="$WORK/bin-echec" CODE=3 CHECK='[ "$(cat "$dir/calls")" = 1 ]' \
cas "kamal : collision hors deploy/redeploy → pas de nouvel essai" "kamal …" refus "failed commit on ref" \
  DEPLOY_COMMAND="build push" DEPLOY_DESTINATION= KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=1 FAIL_MESSAGE="$collision"

EXTRA_PATH="$WORK/bin-echec" CHECK='[ "$(cat "$dir/calls")" = 1 ]' \
cas "kamal : succès dont la sortie contient le message → pas de nouvel essai" "kamal …" ok "" \
  DEPLOY_COMMAND=deploy DEPLOY_DESTINATION= KAMAL_RETRY_DELAY=0 \
  KAMAL_CALLS="$calls" FAIL_TIMES=0 FAIL_MESSAGE="$collision"

echo
echo "$passed ok, $failed en échec"
[ "$failed" -eq 0 ]
