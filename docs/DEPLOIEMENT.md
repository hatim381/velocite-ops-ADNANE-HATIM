# Déployer VéloCité depuis zéro

Complété chaque jour (sections 1 à 4 et 7 : jour 2). Le test : quelqu'un qui
n'a jamais vu ce dépôt monte la plateforme en suivant ce document, sans
poser de question. Toutes les commandes pour PowerShell (Windows, macOS
ou Linux), depuis la racine du dépôt.

## 1. Ce qu'il faut sur le poste

Le module marche sous Windows, sous macOS (processeur Intel ou Apple) et
sous Linux (processeur Intel ou AMD). Les scripts du dépôt se lancent dans
PowerShell : Windows PowerShell 5.1, fourni avec Windows, ou PowerShell 7
(commande `pwsh`) sous macOS et Linux. Les chemins s'écrivent avec des barres obliques
(`./scripts/up.ps1`) : c'est la forme qui marche sur les deux.

| Outil | Version | Rôle |
|---|---|---|
| Docker | Windows, macOS : Docker Desktop à jour (Windows : moteur WSL 2) ; Linux : Docker Engine et le plugin Compose | construit les images, fait tourner les nodes kind |
| PowerShell | Windows : 5.1, fourni ; macOS : 7, `brew install --cask powershell` ; Linux : 7, learn.microsoft.com, "Installer PowerShell sur Linux" | les scripts |
| Git | Windows : Git pour Windows ; macOS : `xcode-select --install` ; Linux : `sudo apt install git` | versionne le dépôt ; fournit le `diff` de `kubectl diff` sous Windows |
| kind | 0.33.0 | le cluster Kubernetes local |
| OpenTofu | 1.13.1 | l'infrastructure décrite en code |
| kubectl | 1.37.1 | le client Kubernetes |
| argo | 4.1.5 | le client Argo Workflows |

Les quatre derniers s'installent d'un coup, à version fixe et hash
vérifié, depuis la racine du dépôt (sous macOS et Linux : `pwsh
./scripts/installer-outils.ps1`) :

```powershell
./scripts/installer-outils.ps1
# fermez puis rouvrez PowerShell, puis :
kind version ; tofu version ; kubectl version --client ; argo version --short
(Get-Command kubectl).Source     # doit contenir velocite-outils
```

Le script ajoute aussi une ligne à votre profil PowerShell (et, sous macOS
et Linux, à `~/.zshrc` ou `~/.bashrc`) : sans elle, le `kubectl` de Docker
Desktop, plus ancien, passerait avant le vôtre. Hors de PowerShell, la
vérification s'écrit `command -v kubectl`.

Mémoire : 8 Go alloués à Docker Desktop au minimum, 12 Go conseillés.
Réglage : Docker Desktop, Settings, Resources. Sous Linux, Docker Engine
utilise directement la mémoire du poste.

Différences entre les deux systèmes :

| | Windows | macOS et Linux |
|---|---|---|
| Dossier de travail conseillé | `C:\cours` | `~/cours` |
| Appel HTTPS en ligne de commande | `curl.exe` (dans PowerShell 5.1, `curl` désigne autre chose) | `curl` |
| Scripts refusés ("l'exécution de scripts est désactivée") | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, une fois | sans objet |
| La phrase du state, hors PowerShell | sans objet | `read -rs TF_VAR_phrase_etat; export TF_VAR_phrase_etat` |

Kubernetes ne démarre que si Docker tourne en cgroup v2. Vérification :
`docker info --format '{{.CgroupVersion}}'` doit répondre `2`. Sous
macOS, c'est toujours le cas avec un Docker Desktop à jour ; sous Linux,
avec toute distribution de moins de trois ans. Sous Windows,
s'il répond `1`, mettez d'abord Docker Desktop à jour ; si c'est toujours
`1`, créez `%USERPROFILE%\.wslconfig` avec ces deux lignes, puis
`wsl --shutdown` et relancez Docker Desktop :

```
[wsl2]
kernelCommandLine = cgroup_no_v1=all
```

`up.ps1` fait ce contrôle et s'arrête avec ce message plutôt qu'avec
une erreur de kubeadm.

## 2. La phrase de passe du state

```powershell
$env:TF_VAR_phrase_etat = Read-Host "Phrase du state"
```

La phrase chiffre les states des couches 10 et 20, qui contiennent les mots de
passe générés. Au moins 16 caractères (sinon : `passphrase is too short`). Elle
se garde hors du dépôt (gestionnaire de mots de passe), ne s'écrit dans aucun
fichier, et se retape dans chaque nouveau terminal. Perdue : on ne peut plus
lire les states ; le cluster continue de tourner, mais il faut tout recréer
avec de nouveaux secrets.

## 3. Tout monter, en une commande

Après avoir défini la phrase :

```powershell
./scripts/up.ps1 -Env dev
```

Le script vérifie les prérequis (outils, Docker en cgroup v2, phrase), puis
enchaîne dans l'ordre : cluster kind, construction et chargement des images,
outils (couche 10), environnement et secrets (couche 20), applications
Kubernetes, WorkflowTemplate et CronWorkflow du bilan, puis tests de fumée.
Il attend les nœuds, le Job d'initialisation et les workloads. Chaque étape
est chronométrée et le relevé s'affiche à la fin.

Options : `-SansImages` saute la construction des images (déjà chargées) ;
`-Leger` crée un seul nœud et retire Loki et Alloy (poste à 8 Go).

Pour vérifier qu'une installation existante est déjà conforme sans appliquer
de changement, utiliser `-Controle` :

```powershell
./scripts/up.ps1 -Env dev -Controle
```

Le contrôle lance `tofu plan -detailed-exitcode` sur les trois couches et
`kubectl diff -k` sur l'overlay. Code 0 / sortie `No changes` et diff vide
signifient que le second passage ne changerait rien. Un plan avec changements
ou une différence Kubernetes arrête le script ; examiner la sortie avant
tout nouvel `apply`.

## 4. Les étapes, une par une

Pour chaque étape : la commande, ce qu'on doit voir, comment le vérifier.

### 4.1 Libérer le port 8443

Depuis `app`, si VéloCité tourne encore en Docker Compose :

```powershell
docker compose down
```

Sans `-v` : les conteneurs s'arrêtent, les données restent.

### 4.2 Le cluster (couche 00)

```powershell
docker pull "mirror.gcr.io/kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed"
tofu -chdir=infra/00-cluster init
tofu -chdir=infra/00-cluster plan
tofu -chdir=infra/00-cluster apply
```

Le plan annonce `1 to add, 0 to change, 0 to destroy` : un cluster `velocite`,
un control-plane qui publie 30443 vers 8443 et 30444 vers 9443 sur
`127.0.0.1`, un worker. Vérifier :

```powershell
kubectl config use-context kind-velocite
kubectl get nodes
tofu -chdir=infra/00-cluster plan
```

Attendu : `velocite-control-plane` et `velocite-worker` en `Ready`
(Kubernetes v1.36.4), puis `No changes.` au second plan.

### 4.3 Les outils (couche 10)

La phrase définie :

```powershell
tofu -chdir=infra/10-outils init
tofu -chdir=infra/10-outils apply
kubectl get pods -n argo
kubectl get pods -n observabilite
```

Attendu : `11 added`, puis tous les pods en `Running`, colonne READY pleine :
Argo (serveur, contrôleur), Prometheus (serveur, alertmanager,
kube-state-metrics, pushgateway), Grafana, Loki, Alloy. metrics-server tourne
dans `kube-system`. Deux à cinq minutes.

### 4.4 L'environnement dev (couche 20)

```powershell
tofu -chdir=infra/20-env init
tofu -chdir=infra/20-env workspace select -or-create dev
tofu -chdir=infra/20-env validate
tofu -chdir=infra/20-env plan '-var-file=envs/dev.tfvars'
tofu -chdir=infra/20-env apply '-var-file=envs/dev.tfvars'
```

Les apostrophes autour de `-var-file=...` sont nécessaires dans PowerShell :
sans elles, il coupe l'option au niveau du point (`Too many command line
arguments`).

Attendu : `45 to add`, puis `45 added`. Vérifier sans afficher de secret :

```powershell
kubectl -n velocite-dev get quota,limitrange,networkpolicy,secrets
kubectl -n velocite-dev run essai --image=mirror.gcr.io/library/busybox:1.37 --restart=Never -- id
tofu -chdir=infra/20-env plan '-var-file=envs/dev.tfvars'
```

Attendu : le quota `plafonds`, le LimitRange `defauts`, les règles
`tout-refuser` et `autoriser-dns`, six Secrets (dont `velocite-db` à 9 clés et
`velocite-app` à 8). Le pod `essai` est refusé :
`Forbidden ... violates PodSecurity "restricted:latest"`. C'est le résultat
voulu. Le dernier plan répond `No changes.`

## 5. Accéder à la plateforme

Depuis le poste, seul le frontal nginx est publié. Ouvrir l'URL de
l'environnement voulu :

| Environnement | Adresse HTTPS | Namespace |
|---|---|---|
| dev | `https://localhost:8443` | `velocite-dev` |
| prod | `https://localhost:9443` | `velocite-prod` |

La route `/api/version` indique l'environnement et la version de l'API. Le
certificat TLS est signé par l'autorité propre à l'environnement ; ne pas
désactiver la vérification du certificat. Pour valider l'accès TLS, les rôles
applicatifs et le durcissement réseau depuis la racine du dépôt :

```powershell
./scripts/smoke.ps1 -Env dev
./scripts/smoke.ps1 -Env prod
```

Le script récupère l'autorité de certification depuis le state OpenTofu,
teste l'API et vérifie qu'un pod non autorisé ne peut pas joindre PostgreSQL.
Les mots de passe et autres secrets restent dans les Secrets Kubernetes ; ils
ne sont pas copiés dans ce document. Seuls les flux nécessaires entre
services sont ouverts par les NetworkPolicy, les autres restent fermés.

## 6. Tout détruire

La destruction supprime le cluster kind et tous ses environnements Kubernetes,
y compris leurs données persistantes. Vérifier que les données utiles ont une
sauvegarde SQL conservée hors de Git avant de continuer. Depuis la racine du
dépôt :

```powershell
./scripts/down.ps1
```

Le script demande de confirmer en tapant `oui`, détruit la couche cluster,
puis efface les states devenus obsolètes des couches 10 et 20. Pour refuser,
taper toute autre réponse : rien ne sera détruit. `./scripts/down.ps1 -Force`
saute la confirmation et ne doit être utilisé qu'en connaissance de cause.
Les fichiers locaux ignorés par Git, notamment les sauvegardes et les
secrets générés, ne sont pas envoyés ni supprimés par ce script.

## 7. Quand ça bloque

| Symptôme | Cause probable | Que faire |
|---|---|---|
| `seed` sort en code 75, `jamais_pret cible=postgres` (Compose) | une ancienne base garde l'ancien mot de passe | `docker compose down -v`, puis `docker compose up -d` |
| `port 8443 ... already allocated` | VéloCité tourne encore en Compose, ou un ancien cluster | `docker compose down` depuis `app` ; `kind get clusters` |
| `passphrase is too short` | phrase du state de moins de 16 caractères | la redéfinir, plus longue |
| `Too many command line arguments` sur `-var-file` | PowerShell coupe l'option au point | l'écrire entre apostrophes : `'-var-file=envs/dev.tfvars'` |
| `Workspace dev mais env = prod` | mauvais fichier de variables pour ce workspace | changer de fichier ou de workspace |
| `decryption failed` | mauvaise phrase du state, pas un verrou | retaper la bonne phrase ; rien n'est perdu |
| Le pod `essai` démarre | étiquettes Pod Security absentes | relire `modules/espace/main.tf` |
| Plan : `1 to destroy, 1 to add` sur le cluster | un argument qui recrée le cluster a changé | ne pas taper `yes` : relire le plan |
