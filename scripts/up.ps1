<#
.SYNOPSIS
  Monte VéloCité de zéro sur le poste. Rejouable : un second passage ne
  change rien.

.DESCRIPTION
  Monte la plateforme en couches, déploie les applications et le bilan,
  puis lance les tests de fumée. -Controle vérifie l'idempotence sans apply.

.EXAMPLE
  $env:TF_VAR_phrase_etat = Read-Host "Phrase du state"
  .\scripts\up.ps1 -Env dev
#>
param(
    [ValidateSet("dev", "prod")][string]$Env = "dev",
    [switch]$Leger,
    [switch]$SansImages,
    [switch]$Controle
)
. "$PSScriptRoot/commun.ps1"

Test-Prerequis -Outils docker, kind, tofu, kubectl
Test-PhraseEtat
$ns = "velocite-$Env"
[string[]]$varsCluster = @()
if ($Leger) { $varsCluster = @("-var=nb_workers=0") }

function Test-PlanSansChangement {
    param(
        [Parameter(Mandatory)][string]$Couche,
        [string[]]$Variables = @(),
        [string]$Workspace
    )

    $workspaceAvant = $env:TF_WORKSPACE
    if ($Workspace) { $env:TF_WORKSPACE = $Workspace }
    try {
        $arguments = @("-chdir=$Racine/infra/$Couche", "plan", "-detailed-exitcode", "-input=false", "-lock=false") + $Variables
        & tofu @arguments
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            throw "Le plan de infra/$Couche n'est pas vide (code $code). Relisez les changements avant tout apply."
        }
    } finally {
        if ($null -eq $workspaceAvant) {
            Remove-Item Env:\TF_WORKSPACE -ErrorAction SilentlyContinue
        } else {
            $env:TF_WORKSPACE = $workspaceAvant
        }
    }
}

if ($Controle) {
    Invoke-Etape "Contrôle d'idempotence (infra/00-cluster)" {
        $noeuds = kubectl get nodes -o json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or -not $noeuds.items) { throw "Impossible de lire les nœuds du cluster kind-velocite." }
        [string[]]$varsControleCluster = @()
        if (@($noeuds.items).Count -eq 1) { $varsControleCluster = @("-var=nb_workers=0") }
        Test-PlanSansChangement "00-cluster" $varsControleCluster
    }

    Invoke-Etape "Contrôle d'idempotence (infra/10-outils)" {
        $loki = kubectl -n observabilite get statefulset loki --ignore-not-found -o name
        if ($LASTEXITCODE -ne 0) { throw "Impossible de vérifier le profil des outils dans observabilite." }
        $profilControle = if ($loki) { "false" } else { "true" }
        [string[]]$varsControleOutils = @("-var=leger=$profilControle")
        Test-PlanSansChangement "10-outils" $varsControleOutils
    }

    Invoke-Etape "Contrôle d'idempotence (infra/20-env, workspace $Env)" {
        Test-PlanSansChangement "20-env" @("-var-file=envs/$Env.tfvars") $Env
    }

    Invoke-Etape "Contrôle d'idempotence (deploy/overlays/$Env)" {
        & kubectl diff -k "deploy/overlays/$Env"
        $code = $LASTEXITCODE
        if ($code -ne 0) { throw "kubectl diff a détecté un écart ou une erreur (code $code)." }
    }

    Show-Releve
    return
}

Invoke-Etape "Cluster kind (infra/00-cluster)" {
    Invoke-Commande tofu "-chdir=$Racine/infra/00-cluster" init -input=false
    Invoke-Commande tofu "-chdir=$Racine/infra/00-cluster" apply -input=false -auto-approve @varsCluster
    Invoke-Commande kubectl config use-context kind-velocite
    Invoke-Commande kubectl wait --for=condition=Ready nodes --all --timeout=180s
}

if (-not $SansImages) {
    Invoke-Etape "Images VéloCité, construites et chargées dans kind" {
        & "$PSScriptRoot/charger-images.ps1"
    }
}

# "$valeurLeger" et non "$leger" : PowerShell ne distingue pas la casse des
# variables, et $leger écraserait le switch $Leger.
$valeurLeger = if ($Leger) { "true" } else { "false" }

Invoke-Etape "Outils du cluster (infra/10-outils)" {
    Invoke-Commande tofu "-chdir=$Racine/infra/10-outils" init -input=false
    Invoke-Commande tofu "-chdir=$Racine/infra/10-outils" apply -input=false -auto-approve "-var=leger=$valeurLeger"
    Invoke-Commande kubectl -n argo wait --for=condition=Ready pods --all --timeout=300s
    Invoke-Commande kubectl -n observabilite wait --for=condition=Ready pods --all --timeout=300s
}

Invoke-Etape "Environnement $Env : namespace, garde-fous, secrets (infra/20-env)" {
    Invoke-Commande tofu "-chdir=$Racine/infra/20-env" init -input=false
    Invoke-Commande tofu "-chdir=$Racine/infra/20-env" workspace select -or-create $Env
    Invoke-Commande tofu "-chdir=$Racine/infra/20-env" apply -input=false -auto-approve "-var-file=envs/$Env.tfvars"
}

Invoke-Etape "Applications VéloCité ($Env)" {
    Invoke-Commande kubectl apply -k "deploy/overlays/$Env"
    Invoke-Commande kubectl -n $ns wait --for=condition=complete job/initialisation --timeout=300s
    foreach ($deploiement in @("api", "ingest", "nginx", "loadgen", "redis")) {
        Invoke-Commande kubectl -n $ns rollout status "deployment/$deploiement" --timeout=300s
    }
    foreach ($etatfulset in @("postgres", "garage")) {
        Invoke-Commande kubectl -n $ns rollout status "statefulset/$etatfulset" --timeout=300s
    }
}

Invoke-Etape "Workflow et calendrier du bilan quotidien ($Env)" {
    Invoke-Commande kubectl -n $ns apply -f workflows
}

Invoke-Etape "Tests de fumée ($Env)" {
    & "$PSScriptRoot/smoke.ps1" -Env $Env -Strict
}

Show-Releve
