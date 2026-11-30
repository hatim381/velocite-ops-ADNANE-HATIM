# Relecture indépendante — préparation du 30 novembre

**Relecteur :** assistant IA Codex, à la demande de Hatim. Hatim indique travailler seul ; ce document ne prétend pas être écrit par un binôme humain.

**Périmètre relu :** `scripts/up.ps1`, le tableau « Les preuves » de `README.md` et les sections « Tout monter » / « Tout détruire » de `docs/DEPLOIEMENT.md`.

**Méthode :** lecture des fichiers et vérification syntaxique PowerShell de `up.ps1` ; contrôle des espaces avec `git diff --check`. Aucun déploiement ni apply n’a été lancé pendant cette relecture.

**Constat :** `up.ps1` enchaîne les couches, attend les ressources, applique l’application et les workflows, puis lance les tests de fumée. Le mode `-Controle` se limite aux plans OpenTofu détaillés et au diff Kustomize.

**Preuves observées :** dans le résultat du vérificateur fourni par Hatim, les trois plans OpenTofu et le diff Kustomize sont indiqués OK. Les commandes et résultats attendus sont renseignés dans le tableau du README.

**Remarque :** cette revue technique indépendante ne remplace pas une relecture par un binôme humain si celle-ci est exigée par l’enseignant.
