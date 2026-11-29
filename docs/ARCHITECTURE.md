# Architecture cible de VéloCité sur Kubernetes

Croquis du lundi (atelier 1) en place ; la version Kubernetes complète vient
après l'atelier 5. Ce document se lit avant `DEPLOIEMENT.md` et
`RUNBOOK.md` : ce qui tourne, où, et pourquoi.

## Vue d'ensemble

Un schéma : les services, qui appelle qui, ce qui vient du poste. Lundi, un
croquis à partir de l'inventaire ; mercredi, les namespaces s'y ajoutent.

Le schéma s'écrit en Mermaid, un format texte que GitHub affiche comme un
dessin. Les flèches se génèrent à partir de la section 2 de l'inventaire,
depuis le dossier `app` :

Windows :

```powershell
$c = docker compose --profile "*" config --format json | ConvertFrom-Json
foreach ($s in $c.services.PSObject.Properties) {
  foreach ($d in $s.Value.depends_on.PSObject.Properties) {
    "  {0} --> {1}" -f $s.Name, $d.Name } }
```

macOS et Linux :

```bash
docker compose --profile "*" config --format json | jq -r '.services | to_entries[]
  | .key as $s | (.value.depends_on // {}) | keys[] | "  \($s) --> \(.)"'
```

Collez les lignes sous `flowchart LR`, puis ajoutez ce que les dépendances ne
disent pas : le poste qui appelle nginx sur 8443, les trois réseaux
(`docker compose config --networks`). Exemple de forme, sans rapport avec
VéloCité :

```mermaid
flowchart LR
  poste([Poste]) -- 443 --> web
  web --> mailer
  mailer --> smtp
```

Votre schéma (croquis du lundi, VéloCité en Docker Compose) :

```mermaid
flowchart LR
  poste([Poste]) -- "HTTPS 127.0.0.1:8443" --> nginx

  subgraph frontal["Réseau frontal"]
    loadgen[loadgen<br/>client témoin]
  end

  subgraph appli["Réseau appli"]
    nginx[nginx<br/>frontal TLS]
    api[api]
    ingest[ingest]
  end

  subgraph donnees["Réseau donnees (interne)"]
    postgres[(postgres)]
    redis[(redis)]
    garage[(garage S3)]
    init_stockage[[init-stockage<br/>job]]
    seed[[seed<br/>job]]
    batch[[batch<br/>job, profil batch]]
  end

  loadgen -- 8443 --> nginx
  nginx -- 8080 --> api
  nginx -- 8081 --> ingest
  api --> postgres
  api --> redis
  api --> garage
  ingest --> postgres
  batch --> postgres
  batch --> garage
  init_stockage --> garage
  seed --> postgres
  seed --> garage
```

Les flèches montrent qui appelle qui pendant le fonctionnement. L'ordre de
démarrage (qui attend qui) est dans la section 2 de `INVENTAIRE.md`.

- Seul nginx est joignable depuis le poste, et seulement sur `127.0.0.1`.
- nginx est dans deux réseaux : `frontal` (côté client témoin) et `appli`
  (côté API). api et ingest sont dans `appli` et `donnees`.
- Le réseau `donnees` est interne : les bases n'ont aucun accès vers
  l'extérieur, et rien de l'extérieur ne les atteint.
- Trois volumes gardent les données entre deux lancements : `pgdata`,
  `redisdata`, `garagedata`.
- Le job `verif` (profil `verif`, non dessiné) teste le durcissement depuis
  les réseaux `donnees` et `frontal`.

## Les layers d'infrastructure

| Layer | Dossier | Ce qu'il crée | Fréquence |
|---|---|---|---|
| | | | |

## Les deux environnements

| | dev | prod |
|---|---|---|
| | | |

## Ce qui garde la plateforme durcie

## La supervision

## Les choix et ce qu'on a écarté

| Choix | Écarté | Pourquoi |
|---|---|---|
| | | |

## Ce qui reste hors périmètre
