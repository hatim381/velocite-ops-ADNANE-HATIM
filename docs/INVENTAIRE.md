# Inventaire de la configuration de VéloCité v2

Relevé le 29 novembre 2026, VéloCité v2 démarrée par `docker compose up -d`
et vérifiée par `curl` sur `https://localhost:8443/api/version` (réponse :
environnement `local`, API `2.0.0`). Chaque section pose une question et
donne la commande qui y répond ; les doutes sont en section 6.

Toutes les commandes se lancent depuis le dossier `app`, VéloCité démarrée.
Sous Windows, dans PowerShell ; sous macOS et Linux, dans le Terminal (`jq`
doit être installé : `jq --version`).

Avant la section 1, une seule fois par terminal (Windows) :

```powershell
$c = docker compose --profile "*" config --format json | ConvertFrom-Json
```

`--profile "*"` compte aussi les services rangés dans un profil (`batch` et
`verif`), que `docker compose up` ne lance pas.

## 1. Les services

Combien de services ? Lesquels tournent en continu, lesquels s'exécutent une
fois et s'arrêtent (des jobs) ?

```
docker compose --profile "*" config --services
docker compose ps -a --format "table {{.Service}}\t{{.Status}}"
```

`Up` : un service qui tourne. `Exited (0)` : un job qui a fini sans erreur.
Les rôles sont dans `app/README.md`, section Les services. Les ports publiés
sur le poste :

```
docker compose ps --format "table {{.Service}}\t{{.Ports}}"
```

11 services au total : 7 tournent en continu, 4 sont des jobs.

| Service | Rôle | Service ou job ? | Ports publiés |
|---|---|---|---|
| api | Comptes, trajets, statistiques, exports | Service | Aucun |
| ingest | Réception de la télémétrie des vélos | Service | Aucun |
| nginx | Frontal HTTPS, point d'entrée unique | Service | `127.0.0.1:8080`, `127.0.0.1:8443` |
| loadgen | Générateur d'activité et client témoin | Service | Aucun |
| postgres | Base de données relationnelle | Service | Aucun |
| redis | Cache et limitation de débit | Service | Aucun |
| garage | Stockage objet compatible S3 | Service | Aucun |
| init-stockage | Création des clés et buckets S3 | Job | Aucun |
| seed | Remplissage de la base et des comptes | Job | Aucun |
| batch | Bilan quotidien (profil `batch`) | Job | Aucun |
| verif | Tests du durcissement (profil `verif`) | Job | Aucun |

Seul nginx publie des ports sur le poste, et uniquement sur `127.0.0.1`. Les
ports 5432, 6379, 8080, 8081 et 9100 des autres services restent internes
aux réseaux Docker : exposer un port dans une image ne le publie pas.

Question : `batch` et `verif` n'apparaissent pas dans `docker compose ps`.
Pourquoi ?

Ils sont rangés dans un profil. Un service de profil n'est pas créé par
`docker compose up` tant qu'on n'active pas ce profil : il n'a donc aucun
conteneur, et `ps` ne liste que les conteneurs existants. `--profile "*"`
les fait apparaître dans la configuration.

## 2. Les dépendances

Qui attend qui pour démarrer ?

Windows :

```powershell
foreach ($s in $c.services.PSObject.Properties) {
  foreach ($d in $s.Value.depends_on.PSObject.Properties) {
    "{0} attend {1} ({2})" -f $s.Name, $d.Name, $d.Value.condition } }
```

macOS et Linux :

```bash
docker compose --profile "*" config --format json | jq -r '.services | to_entries[]
  | .key as $s | (.value.depends_on // {}) | to_entries[]
  | "\($s) attend \(.key) (\(.value.condition))"'
```

Collez la sortie ici, puis répondez : dans quel ordre les services
démarrent-ils ? Les trois conditions (`service_started`, `service_healthy`,
`service_completed_successfully`) sont expliquées sur la slide 11.

```
api           attend postgres      service_healthy
api           attend redis         service_healthy
api           attend seed          service_completed_successfully
ingest        attend postgres      service_healthy
init-stockage attend garage        service_started
loadgen       attend nginx         service_healthy
nginx         attend api           service_healthy
nginx         attend ingest        service_healthy
seed          attend init-stockage service_completed_successfully
seed          attend postgres      service_healthy
```

Les trois conditions :

- `service_started` : le conteneur est lancé, sans garantie qu'il réponde.
- `service_healthy` : sa sonde de santé répond, il est prêt à servir.
- `service_completed_successfully` : le job est terminé avec le code 0.

L'ordre de démarrage :

1. postgres, redis et garage démarrent en parallèle (ils n'attendent personne).
2. init-stockage dès que garage est lancé ; ingest dès que postgres est sain.
3. seed quand postgres est sain et qu'init-stockage a réussi.
4. api quand postgres et redis sont sains et que seed a réussi.
5. nginx quand api et ingest sont sains.
6. loadgen quand nginx est sain.

Ce n'est pas un ordre unique : plusieurs services démarrent en même temps.
Ces dépendances disent qui attend qui au démarrage, pas qui parle à qui
ensuite.

## 3. La configuration qui n'est pas secrète

Quels réglages chaque service reçoit-il en clair ?

Windows :

```powershell
foreach ($s in $c.services.PSObject.Properties) {
  foreach ($e in $s.Value.environment.PSObject.Properties) {
    if ($e.Name -notlike "*_FILE") { "{0}  {1}={2}" -f $s.Name, $e.Name, $e.Value } } }
```

macOS et Linux :

```bash
docker compose --profile "*" config --format json | jq -r '.services | to_entries[]
  | .key as $s | (.value.environment // {}) | to_entries[]
  | select(.key | endswith("_FILE") | not) | "\($s)  \(.key)=\(.value)"'
```

| Paramètre | Service | Valeur locale | Change entre dev et prod ? |
|---|---|---|---|
| `VELOCITE_ENV` | api | `local` | Oui : `dev` ou `prod` |
| `S3_ENDPOINT` | api, batch, seed | `http://garage:3900` | Non : le nom court `garage` désigne le Garage de l'environnement courant |
| `GARAGE_ADMIN_URL` | init-stockage | `http://garage:3903` | Non, même raison |
| `FRONTAL_URL` | loadgen | `https://nginx:8443` | Non, même raison |
| `FRONTAL_CA_PATH` | loadgen | `/run/secrets/ca.crt` | Non : le chemin reste le même, c'est le certificat qui change |
| `EXFIL_INTERVAL` | loadgen | `20m` | Non |
| `POSTGRES_DB` | postgres | `velocite` | Non |
| `POSTGRES_USER` | postgres | `postgres` | Non |
| `DATASETS_DIR` | seed | `/datasets` | Non |

Les variables qui finissent par `_FILE` ne sont pas listées : elles donnent
le chemin d'un fichier secret, pas une valeur.

## 4. Les secrets

Combien de fichiers de secrets le script a-t-il générés, et combien Compose
en déclare-t-il ?

Windows :

```powershell
(Get-ChildItem ./secrets).Count
$c.secrets.PSObject.Properties.Name.Count
```

macOS et Linux :

```bash
ls secrets | wc -l
docker compose --profile "*" config --format json | jq -r '.secrets | keys[]' | wc -l
```

Qui lit quoi :

Windows :

```powershell
foreach ($s in $c.services.PSObject.Properties) {
  "{0}: {1}" -f $s.Name, ($s.Value.secrets.source -join " ") }
```

macOS et Linux :

```bash
docker compose --profile "*" config --format json | jq -r '.services | to_entries[]
  | "\(.key): \([.value.secrets[]?.source] | join(" "))"'
```

Rangez les secrets par famille (mots de passe, adresses de connexion, tokens,
clés S3, certificats) :

Résultat : **35 fichiers générés, 34 déclarés** dans Compose.

| Famille | Fichiers | Lus par |
|---|---|---|
| Mots de passe de la base | `postgres_password`, `pg_svc_api`, `pg_svc_ingest`, `pg_svc_batch`, `pg_svc_seed` | postgres |
| Mots de passe des comptes | `admin_password`, `service_password`, `datasci_password`, `analyst_password`, `support_password` | seed ; loadgen et verif pour certains |
| Mots de passe Redis | `redis_api` (intermédiaire), `redis_sonde` | redis lit `redis_sonde` ; `redis_api` n'est lu par aucun service |
| Adresses de connexion (dérivées) | `database_url_api`, `database_url_ingest`, `database_url_batch`, `database_url_seed`, `redis_url_api`, `redis_users.acl` | api, ingest, batch, seed, redis |
| Jetons et clés | `jwt_secret`, `pseudo_key`, `ingest_device_key`, `garage_rpc_secret`, `garage_admin_token`, `garage_metrics_token` | api, batch, ingest, loadgen, garage, init-stockage |
| Clés S3 | `s3_api_key_id`, `s3_api_secret`, `s3_seed_key_id`, `s3_seed_secret`, `s3_batch_key_id`, `s3_batch_secret` | init-stockage, api, seed, batch |
| Certificats | `ca.crt` (public), `nginx.crt`, `nginx.key`, `postgres.crt`, `postgres.key` | nginx, postgres ; `ca.crt` par tous les clients TLS |

Qui lit quoi, relevé avec la commande ci-dessus :

| Service | Secrets montés |
|---|---|
| api | `database_url_api`, `redis_url_api`, `s3_api_key_id`, `s3_api_secret`, `jwt_secret`, `pseudo_key`, `ca.crt` |
| batch | `database_url_batch`, `s3_batch_key_id`, `s3_batch_secret`, `pseudo_key`, `ca.crt` |
| garage | `garage_rpc_secret`, `garage_admin_token`, `garage_metrics_token` |
| ingest | `database_url_ingest`, `ingest_device_key`, `ca.crt` |
| init-stockage | `garage_admin_token`, `s3_api_key_id`, `s3_api_secret`, `s3_seed_key_id`, `s3_seed_secret`, `s3_batch_key_id`, `s3_batch_secret` |
| loadgen | `ingest_device_key`, `service_password`, `datasci_password`, `ca.crt` |
| nginx | `nginx.crt`, `nginx.key` |
| postgres | `postgres_password`, `pg_svc_api`, `pg_svc_ingest`, `pg_svc_batch`, `pg_svc_seed`, `postgres.crt`, `postgres.key` |
| redis | `redis_users.acl`, `redis_sonde` |
| seed | `s3_seed_key_id`, `s3_seed_secret`, `database_url_seed`, `ca.crt`, `admin_password`, `service_password`, `datasci_password`, `analyst_password`, `support_password` |
| verif | `ca.crt`, `service_password`, `datasci_password`, `support_password`, `ingest_device_key`, `database_url_api`, `database_url_ingest`, `redis_url_api`, `s3_api_key_id`, `s3_api_secret`, `s3_batch_key_id`, `s3_batch_secret` |

Questions :

- Certains secrets en contiennent un autre (ouvrez `secrets/database_url_api`
  et comparez avec `secrets/pg_svc_api`). Lesquels ? Que se passe-t-il si
  l'on change l'un sans l'autre ?
- Un fichier est généré mais déclaré nulle part. Lequel, et pourquoi
  n'est-ce pas une erreur ? Pour le trouver :

Windows :

```powershell
Compare-Object (Get-ChildItem ./secrets).Name $c.secrets.PSObject.Properties.Name
```

macOS et Linux :

```bash
comm -23 <(ls secrets | sort) <(docker compose --profile "*" config --format json | jq -r '.secrets | keys[]' | sort)
```

Indice : cherchez son nom dans `services/init/init.py`.

Réponses :

- **Secrets qui en contiennent un autre.** Chaque `database_url_*` contient
  le mot de passe `pg_svc_*` du même service ; `redis_url_api` et
  `redis_users.acl` contiennent le mot de passe `redis_api`. Si l'on change
  le mot de passe sans changer l'adresse (ou l'inverse), le service présente
  un mot de passe que la base ne connaît pas : la connexion est refusée. On
  les change donc toujours ensemble, côté client et côté serveur.
- **Le fichier déclaré nulle part : `redis_api`.** `compose.yaml` ne le cite
  pas ; seul `services/init/init.py` l'utilise, pour fabriquer
  `redis_url_api` et `redis_users.acl`. Aucun service n'a besoin de le lire
  directement : ce n'est donc pas une erreur, c'est un secret intermédiaire.

## 5. Ce qui change d'un environnement à l'autre

À partir des sections 3 et 4 et de la slide 13 : qu'est-ce qui devra avoir une
valeur différente en dev et en prod ? Une ligne par élément.

Ce qui change :

- La valeur de **chaque secret** : jamais partagée entre dev et prod, pour
  qu'une fuite en test n'ouvre pas la production.
- `VELOCITE_ENV` : `dev` ou `prod`.
- Le **port publié du frontal** : 8443 en dev, 9443 en prod.
- Le **nombre de copies** des services sans état (api, ingest, nginx).
- La **version de l'API** : une nouvelle version passe d'abord en dev, puis
  en prod.

Ce qui reste identique, sinon un test en dev ne prouve rien pour la prod :
les images (au digest près), les noms des services et leurs dépendances, le
durcissement (non-root, lecture seule) et les règles réseau. Les adresses
courtes (`garage`, `postgres`, `nginx`) restent les mêmes, car chacune
désigne le service de son propre environnement.

## 6. Questions ouvertes

- Le compte `service_password` est lu par seed, loadgen et verif : un seul
  compte partagé par plusieurs programmes, est-ce voulu ?
- `verif` lit des secrets de plusieurs autres services (URL de la base,
  clés S3) : c'est normal pour un job de test, mais il ne devra pas tourner
  en production avec ces droits.
- Les volumes `pgdata`, `redisdata` et `garagedata` gardent les données entre
  deux lancements, mais aucune sauvegarde n'est prévue à ce stade.

## 7. Ce que cet inventaire protège

Grâce à cet inventaire, n'importe qui dans l'équipe peut remettre en route le
service de vélos à l'identique, sans dépendre de la mémoire d'une seule
personne et sans exposer les informations privées des usagers.
