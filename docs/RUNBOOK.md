# Runbook d'exploitation de VéloCité

A FAIRE : une section par alerte le jeudi après-midi (atelier 8).
Relu par un autre binôme le vendredi.

Chaque section suit le même ordre :

1. **Ce qu'on voit** : le symptôme, ou l'alerte.
2. **Vérifier** : les commandes qui confirment ou infirment, avec le
   résultat attendu.
3. **Agir** : le geste, et seulement après avoir vérifié.
4. **Confirmer** : la preuve que c'est réglé.

Les alertes renvoient ici par leur annotation `runbook` : chaque section
porte une ancre explicite, sans accent, que GitHub ne modifie pas.

---

<a id="service-indisponible"></a>
## Service indisponible

### Ce qu'on voit

L'alerte `VelociteSansReplicaPret` indique qu'`api`, `ingest` ou `nginx` n'a
aucun réplica disponible depuis 2 minutes. `MiseAJourBloquee` signale qu'un
déploiement ne progresse plus ; dans ce cas, suivre aussi la section
[Retour arrière](#retour-arriere).

### Vérifier

Identifier l'environnement et le déploiement concernés à partir des labels de
l'alerte (`namespace`, `deployment`), puis vérifier l'état, les événements et
la santé observée par un client :

```powershell
kubectl -n velocite-dev get deployments,pods
kubectl -n velocite-dev describe deployment/NOM_DU_DEPLOIEMENT
kubectl -n velocite-dev get events --sort-by=.lastTimestamp
./scripts/smoke.ps1 -Env dev
```

Remplacer `velocite-dev` et `dev` par l'environnement de l'alerte. Lire les
logs du pod concerné si son état ou les événements indiquent un échec :

```powershell
kubectl -n velocite-dev logs NOM_DU_POD --all-containers
```

### Agir

Ne pas augmenter les réplicas à l'aveugle. Corriger la cause identifiée dans
les manifestes ou la configuration versionnée, puis appliquer l'overlay de
l'environnement concerné :

```powershell
kubectl apply -k deploy/overlays/dev
kubectl -n velocite-dev rollout status deployment/NOM_DU_DEPLOIEMENT
```

Si une mise à jour de l'API est bloquée, utiliser la procédure de retour
arrière ci-dessous ; elle rétablit d'abord le service puis corrige le dépôt.

### Confirmer

Vérifier qu'au moins un réplica est disponible, que le déploiement est prêt et
que le smoke test passe. Le diff doit ensuite être vide :

```powershell
kubectl -n velocite-dev get deployments
./scripts/smoke.ps1 -Env dev
kubectl diff -k deploy/overlays/dev
```

---

<a id="retour-arriere"></a>
## Retour arrière (une mise à jour qui casse)

En une phrase : une nouvelle version qui ne démarre pas n'a coupé le service
pour aucun client ; on est revenu à la version d'avant, puis on a corrigé la
vraie cause.

### Ce qu'on voit

`kubectl rollout status` finit par `error: deployment "api" exceeded its
progress deadline` (au bout de 120 s). Un pod de la nouvelle version est en
`CrashLoopBackOff` ; l'ancien pod reste `Running` et sert les clients
(`maxUnavailable: 0`). `old replicas are pending termination` parle des
anciens, qui attendent : c'est le neuf qui bloque.

### Vérifier

Depuis la racine du dépôt, la phrase du state définie. `velocite-dev` se
remplace par `velocite-prod` pour la prod.

```powershell
./scripts/smoke.ps1 -Env dev -PendantIncident     # les clients sont-ils touchés ?
kubectl -n velocite-dev get pods                  # qui va mal ?
kubectl -n velocite-dev describe pod NOM_DU_POD   # code de sortie
kubectl -n velocite-dev logs NOM_DU_POD --previous
kubectl -n velocite-dev rollout history deployment/api
```

`NOM_DU_POD` est le nom du pod en échec, lu dans `get pods`. Lire aussi
`app/CHANGELOG.md` : une version peut exiger une nouvelle configuration.

Cas vécu (API 2.2.0) : le log disait
`event=config_invalide manquant=TRIPS_CACHE_TTL` ; la 2.2.0 exige cette
variable.

### Agir

1. Rétablir tout de suite, dans le cluster :

```powershell
kubectl -n velocite-dev rollout undo deployment/api
kubectl -n velocite-dev rollout status deployment/api
kubectl diff -k deploy/overlays/dev    # non vide : le dépôt veut encore la nouvelle version
```

2. Réparer par le dépôt (jamais `kubectl edit` ni `kubectl set env`, perdus au
prochain `apply`). Cas 2.2.0 : ajouter dans `deploy/base/api.yaml`
`- {name: TRIPS_CACHE_TTL, value: "60"}`, puis :

```powershell
kubectl apply -k deploy/overlays/dev
kubectl -n velocite-dev rollout status deployment/api
```

### Confirmer

```powershell
./scripts/smoke.ps1 -Env dev           # tous les contrôles passés
kubectl diff -k deploy/overlays/dev    # rien
```

Ensuite seulement, promouvoir : changer `newTag` dans
`deploy/overlays/prod/kustomization.yaml`, `apply`, `rollout status`,
`smoke.ps1 -Env prod`, `diff`.

---

<a id="reprise-du-bilan"></a>
## Reprise du bilan quotidien

### Ce qu'on voit

Le CronWorkflow `bilan-quotidien` n'a pas produit le bilan attendu, ou une
étape du workflow est en échec. Le workflow exécute `extract`, `check`,
`aggregate`, puis `publish`. Une étape rejouée apparaît avec un suffixe `(1)` ;
le code de sortie 75 est temporaire et autorise une nouvelle tentative.

### Vérifier

Depuis la racine du dépôt, dans le namespace concerné (`velocite-dev` ou
`velocite-prod`) :

```powershell
argo -n velocite-dev list
argo -n velocite-dev get NOM_DU_WORKFLOW
kubectl -n velocite-dev get cronworkflow bilan-quotidien
kubectl -n velocite-dev get pods
kubectl get --raw "/api/v1/namespaces/observabilite/services/prometheus-prometheus-pushgateway:9091/proxy/metrics" | Select-String "velocite_bilan_dernier_statut"
./scripts/compter-bilan.ps1 -Date 2026-03-12 -Env dev
```

Remplacer le namespace et la date selon le bilan vérifié. `argo get` doit
indiquer `Succeeded` et montrer les quatre étapes terminées ; si une reprise
a eu lieu, la tentative précédente et celle suffixée `(1)` sont visibles.
Le signalement `velocite_bilan_dernier_statut` vaut `1` après un succès et
`0` après un échec. Le comptage doit être supérieur à zéro pour une date
produite.

### Agir

Si le workflow est encore `Running`, attendre avant toute relance. S'il est
`Failed` ou `Error`, relever l'étape fautive et consulter ses logs avant de
corriger la cause :

```powershell
argo -n velocite-dev logs NOM_DU_WORKFLOW
kubectl -n velocite-dev describe pod NOM_DU_POD
```

Après correction, relancer le modèle pour la date concernée :

```powershell
argo -n velocite-dev submit --from workflowtemplate/bilan-quotidien -p date=2026-03-12
argo -n velocite-dev get NOM_DU_NOUVEAU_WORKFLOW
```

Ne pas modifier `BATCH_FAIL_RATE` en exploitation : la valeur `0.3` sert
uniquement à l'exercice de démonstration des reprises. La valeur normale est
`0` dans `workflows/bilan-quotidien.yaml`.

### Confirmer

Vérifier que le nouveau workflow est `Succeeded`, que les étapes sont
terminées, que `velocite_bilan_dernier_statut` vaut `1` dans la Pushgateway
et que `compter-bilan.ps1` trouve des lignes pour la date attendue. Vérifier
également que le modèle du dépôt et le CronWorkflow sont appliqués :

```powershell
kubectl -n velocite-dev diff -f workflows/bilan-quotidien.yaml
kubectl -n velocite-dev get cronworkflow bilan-quotidien
```

---

<a id="budget-erreur"></a>
## Budget d'erreur consommé vite

### Ce qu'on voit

L'alerte `BudgetErreurConsommeVite` signifie que la part d'échecs du client
témoin dépasse 14,4 % sur la dernière heure **et** sur les 5 dernières
minutes pour la route indiquée. Les échecs comprennent les codes HTTP 5xx et
les appels terminés avec le code `erreur`.

### Vérifier

Dans Prometheus, consulter les deux séries de taux pour le namespace et la
route de l'alerte :

```promql
velocite:echecs_client:ratio_rate1h{namespace="velocite-dev", route="/api/stations"}
velocite:echecs_client:ratio_rate5m{namespace="velocite-dev", route="/api/stations"}
```

Dans Grafana, sélectionner le namespace et regarder le panneau
« Disponibilité vue par le client témoin ». Vérifier les pods, les logs et la
réponse du service :

```powershell
kubectl -n velocite-dev get pods
kubectl -n velocite-dev logs deployment/api --all-containers --since=10m
./scripts/smoke.ps1 -Env dev
```

### Agir

Suivre la cause observée dans les logs ou les événements. Corriger la
configuration ou le manifeste dans le dépôt, puis appliquer l'overlay de
l'environnement touché. Si la mise à jour de l'API est bloquée, suivre
[Retour arrière](#retour-arriere). Ne pas masquer le problème en réduisant le
seuil ou en désactivant l'alerte.

### Confirmer

Les deux taux d'échecs repassent sous 14,4 %, les pods concernés sont prêts
et le smoke test passe. Après l'évaluation suivante, l'alerte n'est plus
active dans Prometheus ou Alertmanager.

---

<a id="export-data-science"></a>
## Export data science détecté

### Ce qu'on voit

L'alerte `ExportDataScientist` indique que le compteur
`velocite_rows_exported_total{role="datascientist"}` a augmenté pendant les
5 dernières minutes. Elle signale une activité d'export, pas nécessairement
un incident.

### Vérifier

Confirmer que l'export était prévu et identifier l'opération ou le compte qui
l'a déclenché. Consulter les journaux de l'API autour de l'heure de l'alerte :

```powershell
kubectl -n velocite-dev get pods -l app.kubernetes.io/name=api
kubectl -n velocite-dev logs deployment/api --all-containers --since=10m
```

### Agir

Si l'export est attendu, noter l'opération et ne pas interrompre le service.
S'il est inattendu, préserver l'heure et les journaux, puis appliquer la
procédure de contrôle d'accès de l'équipe avant de modifier les droits du
compte. Ne pas supprimer les données pour faire disparaître l'alerte.

### Confirmer

L'opération est attribuée et justifiée, ou l'accès non attendu a été traité
selon la procédure d'équipe. Vérifier dans Prometheus que le compteur cesse
d'augmenter sur la fenêtre observée et que l'alerte n'est plus active.

---

<a id="restauration"></a>
## Restauration des données

### Ce qu'on voit

PostgreSQL ne démarre plus, son volume persistant a été perdu, ou les données
ont été altérées. Une sauvegarde SQL locale du namespace `velocite-dev` est
disponible dans `sauvegardes/`. Ce dossier contient des données personnelles :
ne jamais l'envoyer sur Git, Moodle ou dans un message.

### Vérifier

Avant toute restauration, vérifier que le StatefulSet et le PVC existent, que
le fichier de sauvegarde n'est pas vide et qu'il s'agit de la sauvegarde faite
après la création de la donnée à protéger :

```powershell
kubectl -n velocite-dev get statefulset,pod,pvc
Get-ChildItem sauvegardes -Filter 'velocite-dev-*.sql' | Sort-Object LastWriteTime
git check-ignore -v sauvegardes
```

La donnée témoin de l'atelier est le client Côté Livraisons (Mérignac) et ses
**250 trajets**, empreinte **`9b7904d63be2`**. En cas de doute sur le fichier,
ne pas restaurer par-dessus la base avant d'avoir confirmé la sauvegarde.

### Agir

Recréer d'abord la base et son volume à partir des manifestes, puis restaurer
le fichier SQL avec le script. Le chemin donné à `-Fichier` doit rester
relatif à la racine du dépôt : `kubectl cp` interpréterait un chemin Windows
commençant par `C:\` comme une spécification de pod.

```powershell
kubectl apply -k deploy/overlays/dev
kubectl -n velocite-dev rollout status statefulset/postgres --timeout=300s
./scripts/restaurer.ps1 -Env dev -Fichier 'sauvegardes/velocite-dev-HORODATAGE.sql'
```

Le script copie le fichier avec `kubectl cp`, le rejoue avec `psql` et
`ON_ERROR_STOP`, puis supprime la copie temporaire dans le pod. Il affiche le
RTO mesuré pour la restauration seule.

### Confirmer

Mesurer la donnée témoin sans la recréer :

```powershell
./scripts/donnees-du-jour.ps1 -Verifier
```

Le résultat attendu est 250 trajets et l'empreinte `9b7904d63be2`. Le RPO
dépend de la fréquence des sauvegardes : avec une sauvegarde chaque nuit,
jusqu'à 24 heures de données peuvent être perdues. RTO restauration seule mesuré : **2,7 s** sur la base déjà redémarrée. Le RTO complet inclut aussi le temps nécessaire à recréer la base ; il reste à mesurer pendant une vraie perte du StatefulSet et du PVC.