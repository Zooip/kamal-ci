# kamal-ci

Workflow GitHub Actions réutilisable pour déployer les projets perso avec
[Kamal](https://kamal-deploy.org) sur `netcup1.lesnarbonne.fr`.

Il remplace le `release.yml` de ~70 lignes copié dans chaque projet : la version de
kamal, l'installation de `bws`, la clé SSH et le cache de build sont gérés ici, une
fois pour tous les projets.

## Utilisation dans un projet

`.github/workflows/release.yml` :

```yaml
name: Release
on:
  workflow_dispatch:
  push:
    branches: [main, master]
jobs:
  deploy:
    uses: Zooip/kamal-ci/.github/workflows/kamal-deploy.yml@main
    with:
      server: netcup1.lesnarbonne.fr
      bws: true
    secrets: inherit
```

Prérequis dans le projet :

- `.kamal/version` : version de kamal (ex. `2.12.0`), la même qu'en local.
- Secrets du repo : `SSH_PRIVATE_KEY` (clé autorisée sur le serveur) et `BWS_ACCESS_TOKEN`
  si `bws: true`.
- `config/deploy.yml` avec `servers.web` égal à l'input `server`.

## Inputs

| input | défaut | rôle |
|---|---|---|
| `server` | `netcup1.lesnarbonne.fr` | hôte pour `ssh-keyscan` |
| `bws` | `true` | installer bws et passer `BWS_ACCESS_TOKEN` à kamal |
| `bws_version` | `1.0.0` | version de la CLI bws |
| `ruby_version` | `3.3.5` | Ruby pour la gem kamal |
| `kamal_version` | *(vide)* | force une version ; sinon `.kamal/version` |
| `destination` | *(vide)* | `kamal … -d <destination>` (review apps) |
| `kamal_command` | `deploy` | `setup`, `redeploy`, … |
| `environment` | `online` | environment GitHub du job |

## Mettre à jour kamal pour tous les projets

Changer `.kamal/version` dans chaque projet (c'est la source de vérité, pas ce repo).
Ce repo ne change que pour bws, Ruby ou les actions tierces.
