# Runbook d'exploitation de VéloCité

A FAIRE : la section Retour arrière le mercredi (atelier 6), la section
Reprise du bilan le jeudi (atelier 7), une section par alerte le jeudi
après-midi (atelier 8). Relu par un autre binôme le vendredi.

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
