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
| Images | `app/` | programmes, dépendances verrouillées, utilisateur sans privilège | à chaque livraison |
| 00 | `infra/00-cluster` | cluster kind, 1 control-plane et 1 worker, ports 8443 et 9443 | rare (la détruire détruit tout) |
| 10 | `infra/10-outils` | metrics-server, Argo, Prometheus, Grafana, Loki, Alloy | quelques fois par an |
| 20 | `infra/20-env` | namespace, quota, limites, réseau fermé, secrets | par environnement |
| Applications | `deploy/base` et `deploy/overlays/` | Services, Deployments, StatefulSets, Job, règles réseau | à chaque version |

## Les deux environnements

| | dev | prod |
|---|---|---|
| Namespace | `velocite-dev` | `velocite-prod` |
| Entrée HTTPS | `https://localhost:8443` (NodePort 30443) | `https://localhost:9443` (NodePort 30444) |
| API | 1 copie | autoscaler de 2 à 4 copies, cible 70 % du CPU |
| ingest et nginx | 1 copie | 2 copies |
| Budgets d'interruption | aucun | api, ingest et nginx, au moins 1 disponible |
| Quota | 2 CPU, 4 Gi, 10 Gi, 30 pods | 3 CPU, 6 Gi, 20 Gi, 40 pods |
| Secrets et certificats | propres à dev | propres à prod |

Les deux partagent `deploy/base` ; chaque overlay ne contient que ses
différences. Une version tourne en dev avant que le tag de prod ne change.

## Ce qui garde la plateforme durcie

- Pod Security `restricted` sur chaque namespace : ni root, ni capacités, ni
  escalade de privilèges.
- Système de fichiers en lecture seule, `emptyDir` borné quand il faut écrire.
- Réseau fermé par défaut ; une NetworkPolicy ouvre chaque flux nécessaire, des
  deux côtés.
- Secrets générés par OpenTofu, montés en fichiers, limités aux clés utiles.
- Mises à jour avec `maxSurge: 1` et `maxUnavailable: 0` : l'ancienne version
  reste tant que la nouvelle n'est pas prête.
- Sondes : un pod pas prêt ne reçoit pas de trafic.

## La supervision

Prometheus collecte les métriques des applications annotées, de
`kube-state-metrics`, de la Pushgateway et des kubelets. Les règles versionnées
sont dans `observability/regles/` ; la couche `infra/10-outils` les charge
dans Prometheus depuis ces fichiers lors d'un `tofu apply`. Prometheus évalue
les règles puis transmet les alertes à Alertmanager. Les alertes sont
consultables dans Prometheus, Alertmanager et Grafana ; aucun canal de
notification externe n'est configuré dans ce laboratoire.

Le client témoin expose ses requêtes par route et code HTTP sur le port 9100.
La règle de disponibilité mesure ainsi l'expérience du client, tandis que
`velocite_rows_exported_total` rend visibles les exports data science. Le
workflow quotidien publie son état dans la Pushgateway pour les alertes de
bilan. Le tableau de bord Grafana versionné est
`observability/dashboards/velocite.json` ; `infra/10-outils` le fournit à
Grafana via une ConfigMap.

Loki stocke les journaux et Alloy les collecte quand le profil n'est pas
léger. Node Exporter est désactivé : sur kind, les nœuds sont des conteneurs
du poste et son mode d'exécution demanderait des privilèges incompatibles avec
le profil `restricted`.

## Les choix et ce qu'on a écarté

| Choix | Écarté | Pourquoi |
|---|---|---|
| | | |

## Ce qui reste hors périmètre
