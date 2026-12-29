# kamal-ci

Workflow GitHub Actions réutilisable pour déployer les projets perso avec
[Kamal](https://kamal-deploy.org) sur `netcup1.lesnarbonne.fr`.

Il remplace le `release.yml` de ~70 lignes copié dans chaque projet : la version de
kamal, l'installation de `bws`, la connexion SSH et le cache de build sont gérés ici, une
fois pour tous les projets.

## Utilisation dans un projet

`.github/workflows/release.yml` :

```yaml
name: Release
on:
  workflow_dispatch:
  push:
    branches: [main, master]
# Un workflow appelé ne peut pas obtenir plus que l'appelant.
permissions:
  contents: read
  packages: write
  attestations: write
  id-token: write
jobs:
  deploy:
    uses: Zooip/kamal-ci/.github/workflows/kamal-deploy.yml@<sha complet> # v1.0.0
    with:
      server: netcup1.lesnarbonne.fr
      bws: true
    secrets:
      SSH_PRIVATE_KEY: ${{ secrets.SSH_PRIVATE_KEY }}
      BWS_ACCESS_TOKEN: ${{ secrets.BWS_ACCESS_TOKEN }}   # à retirer si bws: false
```

- **SHA complet**, avec la version en commentaire : une branche ou un tag peut changer de
  contenu, un SHA non. Le SHA d'une version : `git ls-remote https://github.com/Zooip/kamal-ci 'v*'`
  (pour un tag annoté, prendre la ligne `^{}`).
- **Secrets nommés** plutôt que `secrets: inherit`, qui transmet tous les secrets du dépôt.

`.github/dependabot.yml`, pour recevoir une PR à chaque nouvelle version :

```yaml
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: weekly
```

Prérequis dans le projet :

- `.kamal/version` : version de kamal (ex. `2.12.0`), la même qu'en local.
- Secrets du repo : `SSH_PRIVATE_KEY` (clé autorisée sur le serveur) et `BWS_ACCESS_TOKEN`
  si `bws: true`.
- `config/deploy.yml` avec `servers.web` égal à l'input `server`.

## Inputs

| input | défaut | rôle |
|---|---|---|
| `server` | `netcup1.lesnarbonne.fr` | hôte SSH du serveur |
| `server_host_key` | *(vide)* | clé d'hôte publique (`ssh-ed25519 AAAA…`) ; obligatoire pour un serveur que le workflow ne connaît pas |
| `bws` | `true` | installer bws et passer `BWS_ACCESS_TOKEN` à kamal |
| `bws_version` | `1.0.0` | version de la CLI bws |
| `bws_sha256` | *(vide)* | empreinte du zip linux x86_64 ; obligatoire pour une version que le workflow ne connaît pas |
| `ruby_version` | `3.3` | Ruby pour la gem kamal |
| `kamal_version` | *(vide)* | force une version ; sinon `.kamal/version` |
| `destination` | *(vide)* | `kamal … -d <destination>` (review apps) |
| `kamal_command` | `deploy` | `setup`, `redeploy`, … |
| `environment` | `online` | environment GitHub du job |

## Vérifications

- **Clé d'hôte** : le workflow n'accepte que la clé écrite dans l'étape « Connexion SSH » ou
  passée par `server_host_key`. Serveur inconnu ou clé différente : le déploiement échoue. Si
  la clé du serveur change (réinstallation), la relever **sur le serveur**
  (`cat /etc/ssh/ssh_host_ed25519_key.pub`), puis publier une nouvelle version. En attendant,
  un projet peut la passer par `server_host_key`.
- **bws** : le zip doit correspondre à l'empreinte. Pour changer de version, ajouter dans l'étape
  « Installer bws » l'empreinte publiée par Bitwarden (`bws-sha256-checksums-<version>.txt` dans
  la release) et modifier le défaut de `bws_version`.

## Nouvel essai après une collision de `docker pull`

Le `concurrency` du job ne vaut que pour un repo : deux apps peuvent se déployer en même temps
et tirer la même couche d'image sur le serveur. Avec le store d'images containerd (défaut de
Docker 29), le second pull échoue alors sur `failed commit on ref "layer-sha256:…"`.

Pour ce seul message, et seulement pour `deploy` et `redeploy`, l'étape kamal attend 30 à 60 s
(tirées au hasard) et relance une fois la commande avec `--skip-push` : l'image est déjà sur
ghcr.io. Le pull a lieu avant la prise du lock kamal, rien n'a changé sur le serveur entre-temps.
Toute autre erreur (healthcheck, lock, build…) fait échouer le job sans nouvel essai, avec le
code de sortie de kamal.

## Tests

`.github/workflows/ci.yml` tourne sur chaque PR (celles de Dependabot comprises) et sur `main`.
Rien ne se connecte au serveur ni ne pousse sur ghcr.io.

| job | vérifie |
|---|---|
| `actionlint` | syntaxe des workflows, expressions `${{ }}`, inputs des actions, shellcheck des `run:` |
| `zizmor` | sécurité des workflows (injections, épinglage, permissions) ; les exceptions sont commentées `# zizmor: ignore[…]` sur place |
| Scripts des étapes | `test/steps.sh` : les `run:` de `kamal-deploy.yml`, lancés hors Actions, dont les refus attendus (secret manquant, empreinte bws fausse, clé d'hôte inconnue, commande non interprétée) et le nouvel essai après une collision de pull |
| Essai complet | `kamal-deploy.yml` de bout en bout sur `test/fixture` : Ruby, kamal (`.kamal/version` de ce dépôt), bws, buildx, cache gha, SSH, puis `kamal build push` vers un registre local au runner |

En local : `test/steps.sh` (bash, ruby, ssh-keygen, curl).

L'essai complet a besoin du secret `TEST_SSH_PRIVATE_KEY` : une clé ed25519 jetable, autorisée
sur aucun serveur, déclarée **à la fois** en secret Actions et en secret Dependabot (une PR
Dependabot ne voit que ces derniers) :

```bash
ssh-keygen -t ed25519 -N '' -C kamal-ci-test -f /tmp/kamal-ci-test
gh secret set TEST_SSH_PRIVATE_KEY --repo Zooip/kamal-ci < /tmp/kamal-ci-test
gh secret set TEST_SSH_PRIVATE_KEY --repo Zooip/kamal-ci --app dependabot < /tmp/kamal-ci-test
rm /tmp/kamal-ci-test /tmp/kamal-ci-test.pub
```

`.kamal/version` à la racine ne sert qu'à l'essai : la version utilisée par un projet reste
celle de son propre `.kamal/version`.

## Publier une version

1. Fusionner la PR dans `main`. Les projets, épinglés, ne changent pas encore.
2. Créer un tag semver complet sur le commit fusionné : `git tag -a v1.0.1 -m "…" <sha>`,
   puis `git push origin v1.0.1`. Majeure si un appelant doit changer son `release.yml`. Un tag
   publié ne se déplace pas : corriger, c'est publier la version suivante.
3. Dependabot ouvre une PR dans chaque projet avec le nouveau SHA et le nouveau commentaire de
   version. La fusionner **redéploie** le projet.

Dependabot a besoin de ces tags :

- sans aucun tag de version dans ce dépôt, il ne propose rien aux projets ;
- si un projet épingle un commit qui n'est pas celui d'un tag, il propose le dernier commit de
  `main` au lieu d'une version. Épingler toujours le commit d'un tag.

## Mettre à jour kamal pour tous les projets

Changer `.kamal/version` dans chaque projet (c'est la source de vérité, pas ce repo).
Ce repo ne change que pour bws, Ruby, la clé d'hôte ou les actions tierces.
