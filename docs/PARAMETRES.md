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
| Namespace Kubernetes | `velocite-dev` | `velocite-prod` | `namespace` dans `deploy/overlays/{dev,prod}/kustomization.yaml` |
| Variable `VELOCITE_ENV` de l'API | `dev` | `prod` | `deploy/overlays/{dev,prod}/api.yaml` |
| Version de l'API | `2.2.0` | `2.2.0` | `images.newTag` dans le `kustomization.yaml` de chaque overlay ; promouvoir en prod après validation en dev |
| Entrée HTTPS nginx | `https://localhost:8443` (NodePort `30443`) | `https://localhost:9443` (NodePort `30444`) | `deploy/overlays/{dev,prod}/frontal.yaml` |
| Réplicas API | 1 | HPA de 2 à 4, cible CPU 70 % | dev : `deploy/base/api.yaml` ; prod : `deploy/overlays/prod/disponibilite.yaml` |
| Réplicas ingest et nginx | 1 chacun | 2 chacun | `deploy/overlays/prod/kustomization.yaml` |
| Réplicas loadgen et redis | 1 chacun | 1 chacun | `deploy/base/loadgen.yaml` et `deploy/base/redis.yaml` |
| Versions des images communes | tags déclarés dans la base, mêmes images en dev et prod | identiques à dev | `images` dans `deploy/base/kustomization.yaml` ; seul le tag API est surchargé par les overlays |
| Variables et limites par service | communes aux deux environnements | communes aux deux environnements | manifestes `deploy/base/*.yaml` ; garder secrets et mots de passe dans OpenTofu/Kubernetes Secrets |

Pour contrôler l'état réel sans afficher de secret :

```powershell
kubectl -n velocite-dev get deployments,statefulsets
kubectl -n velocite-dev top pods
kubectl -n velocite-dev describe quota plafonds
```

`kubectl top` donne la consommation mesurée à l'instant du contrôle ; elle
varie avec la charge. Les demandes et limites configurées, elles, se lisent
dans les manifestes de `deploy/base`.

## Le bilan quotidien

Le modèle est défini dans `workflows/bilan-quotidien.yaml` et planifié par
`workflows/cron-bilan.yaml`. Le CronWorkflow référence le WorkflowTemplate
`bilan-quotidien` dans le même namespace.

| Paramètre | Valeur | Emplacement / rôle |
|---|---|---|
| Namespace d'exécution | `velocite-dev` (atelier) ; modèle également applicable en prod | Namespace des ressources Argo et des données de l'environnement |
| Étapes | `extract` → `check` → `aggregate` → `publish` | DAG séquentiel ; une étape ne démarre qu'après le succès de la précédente |
| Reprises | limite 3 ; expression `lastRetry.exitCode == '75'` | `retryStrategy` du template `etape` ; backoff 10 s, facteur 2, maximum 1 min |
| Exécutions simultanées | Mutex `bilan-quotidien` | `spec.synchronization.mutexes` ; un seul bilan à la fois dans le namespace |
| Durée maximale | 3 600 s (1 h) | `spec.activeDeadlineSeconds` du WorkflowTemplate |
| Signalement final | `onExit: signaler` ; Pushgateway `prometheus-prometheus-pushgateway.observabilite.svc:9091` | Publie `velocite_bilan_dernier_statut` même si le workflow échoue : `1` succès, `0` échec |
| Taux d'échec injecté | `0` | `BATCH_FAIL_RATE` dans le template `etape` ; `0.3` est réservé au test des reprises et doit être remis à `0` |
| Planification | `30 2 * * *`, `Europe/Paris` | `workflows/cron-bilan.yaml` ; tous les jours à 02 h 30, `concurrencyPolicy: Forbid` |
| Délai de démarrage | 3 600 s | `startingDeadlineSeconds` du CronWorkflow |
| Historique conservé | 3 succès, 5 échecs | `successfulJobsHistoryLimit` et `failedJobsHistoryLimit` |
| Résultat agrégé | table `daily_region_stats`, clé de date `jour` | Vérifier le nombre de lignes avec `./scripts/compter-bilan.ps1 -Date 2026-03-12 -Env dev` |

Soumission manuelle pour une date, puis vérification du statut et des nœuds :

```powershell
argo -n velocite-dev submit --from workflowtemplate/bilan-quotidien -p date=2026-03-12
argo -n velocite-dev get NOM_DU_WORKFLOW
```

Le contrôle offline du cours porte sur le modèle `workflows/bilan-quotidien.yaml` :

```powershell
argo lint --offline workflows/bilan-quotidien.yaml
```

## Les alertes

Les règles sont déclarées dans `observability/regles/alertes.yaml` et les
règles d'enregistrement dans `observability/regles/enregistrement.yaml`.
`infra/10-outils/main.tf` lit ces fichiers pour configurer Prometheus.
Après toute modification, appliquer la couche 10 et vérifier les règles
chargées dans l'API Prometheus :

```powershell
tofu -chdir=infra/10-outils apply
kubectl get --raw "/api/v1/namespaces/observabilite/services/prometheus-server:80/proxy/api/v1/rules"
```

| Alerte | Condition | Sévérité / action initiale |
|---|---|---|
| `VelociteSansReplicaPret` | Aucun réplica disponible pour `api`, `ingest` ou `nginx` pendant 2 min | Critique ; consulter la section Service indisponible du runbook |
| `MiseAJourBloquee` | La condition `Progressing=false` d'un déploiement persiste 1 min | Critique ; examiner le nouveau pod et suivre Retour arrière si nécessaire |
| `BilanEchoue` | `velocite_bilan_dernier_statut == 0` | Critique ; examiner le workflow en échec, ne pas relancer à l'aveugle en cas de code 2 |
| `BilanEnRetard` | Aucun succès depuis plus de 26 h | Avertissement ; vérifier le CronWorkflow et suivre Reprise du bilan |
| `BudgetErreurConsommeVite` | Part des échecs au-dessus de 14,4 % sur 1 h et 5 min, par namespace et route | Critique ; vérifier les deux fenêtres, le panneau de disponibilité et les pods |
| `ExportDataScientist` | Hausse des lignes exportées par le rôle `datascientist` sur 5 min | Avertissement ; vérifier si l'export correspond à une opération attendue |

Les règles ajoutées ont leurs tests dans `observability/tests/alertes_test.yaml`.
Les valider localement sans toucher au cluster :

```powershell
./scripts/promtool.ps1 check rules observability/regles/alertes.yaml
./scripts/promtool.ps1 test rules observability/tests/alertes_test.yaml
```
