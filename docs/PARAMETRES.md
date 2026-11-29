# Paramètres de la plateforme

Tout ce qui se règle, l'endroit où on le règle, les écarts entre dev et prod.
Règle : un paramètre a un seul endroit où on le modifie.

## Couche 00 - le cluster

Fichier : `infra/00-cluster/variables.tf`.

| Variable | Défaut | Rôle |
|---|---|---|
| `nom_cluster` | `velocite` | Nom du cluster ; le contexte kubectl devient `kind-velocite` |
| `image_noeud` | `kindest/node:v1.36.4@sha256:099e...` | Fixe la version de Kubernetes, épinglée par digest |
| `nb_workers` | `1` | Nombre de workers ; `0` avec `-Leger` (poste à 8 Go), au plus 3 |
| `ports_exposes` | 30443 vers 8443, 30444 vers 9443 | Ports publiés sur `127.0.0.1` : frontal dev, frontal prod |

Fixés dans `main.tf` : sous-réseau des pods `10.244.0.0/16`, des Services
`10.96.0.0/12`. Sorties : `contexte_kubectl`, `endpoint`, `kubeconfig_path`
(le kubeconfig donne les droits d'administration : ignoré par Git).

## Couche 10 - les outils

Fichier : `infra/10-outils/variables.tf` ; versions des charts dans `main.tf`,
réglages dans `valeurs/`.

| Variable | Défaut | Rôle |
|---|---|---|
| `leger` | `false` | `true` retire Loki et Alloy, et garde 1 jour de métriques au lieu de 3 |
| `environnements` | `velocite-dev`, `velocite-prod` | Namespaces dont Alloy collecte les logs |
| `phrase_etat` | aucun (`$env:TF_VAR_phrase_etat`) | Chiffre le state ; 16 caractères minimum ; jamais dans un fichier |

Installé : metrics-server (`kube-system`), Argo Workflows (`argo`),
Prometheus, Alertmanager, Pushgateway, Grafana, Loki, Alloy
(`observabilite`). Le mot de passe Grafana sort par
`tofu -chdir=infra/10-outils output -raw grafana_mot_de_passe`.

## Couche 20 - un environnement

Fichiers : `infra/20-env/envs/dev.tfvars` et `envs/prod.tfvars`. Le workspace
OpenTofu doit porter le même nom que `env` : la garde `garde_workspace`
refuse sinon.

| Variable | dev | prod | Rôle |
|---|---|---|---|
| `env` | `dev` | `prod` | Nom de l'environnement ; namespace `velocite-<env>` |
| `quota.cpu_demande` | `2` | `3` | Somme des CPU demandés par tous les pods |
| `quota.memoire_limite` | `4Gi` | `6Gi` | Somme des limites mémoire |
| `quota.stockage` | `10Gi` | `20Gi` | Somme du stockage persistant demandé |
| `quota.nb_pvc` | `6` | `6` | Nombre de volumes persistants |
| `quota.nb_pods` | `30` | `40` | Nombre de pods |
| `duree_certificats_h` | `2160` | `2160` | Validité des certificats serveur (90 jours), renouvelés au prochain apply dans les 30 derniers jours |

Fixés dans `modules/espace/main.tf` : Pod Security `restricted` (enforce et
warn) ; LimitRange par défaut 50m / 64Mi réservés, 500m / 256Mi au maximum ;
réseau fermé (`tout-refuser`) sauf le DNS (`autoriser-dns`, port 53 UDP et TCP
vers kube-dns).

## Les secrets

Créés par `infra/20-env/modules/secrets/main.tf`, différents pour chaque
environnement, gardés dans le state chiffré. Ils ne sont jamais écrits dans
un fichier du dépôt.

| Secret Kubernetes | Clés | Lu par |
|---|---|---|
| `velocite-db` | `postgres_password`, `pg_svc_api`, `pg_svc_ingest`, `pg_svc_batch`, `pg_svc_seed`, `database_url_api`, `database_url_ingest`, `database_url_batch`, `database_url_seed` (9) | postgres, api, ingest, batch, initialisation |
| `velocite-app` | `admin_password`, `service_password`, `datasci_password`, `analyst_password`, `support_password`, `jwt_secret`, `ingest_device_key`, `pseudo_key` (8) | initialisation, api, ingest, loadgen, batch |
| `velocite-redis` | `redis_users.acl`, `redis_sonde`, `redis_url_api` (3) | redis, api |
| `velocite-garage` | `garage_rpc_secret`, `garage_admin_token`, `garage_metrics_token`, `s3_api_key_id`, `s3_api_secret`, `s3_seed_key_id`, `s3_seed_secret`, `s3_batch_key_id`, `s3_batch_secret` (9) | garage, initialisation, api, batch |
| `velocite-tls-nginx` | `tls.crt`, `tls.key` (2) | nginx |
| `velocite-tls-postgres` | `postgres.crt`, `postgres.key` (2) | postgres |
| `velocite-ca` (ConfigMap) | `ca.crt` (1, public) | tous les clients TLS |

Les URL de connexion et l'ACL Redis sont construites avec les mêmes mots de
passe que ceux donnés aux serveurs : un `apply` qui ne change rien ne les
régénère pas, et une rotation se fait des deux côtés à la fois.

## Les applications

| Paramètre | dev | prod | Où |
|---|---|---|---|
| | | | |

## Le bilan quotidien

## Les alertes
