# Un namespace qui naît fermé : quota, limites par défaut, sécurité des pods
# imposée, aucun flux réseau autorisé sauf la résolution DNS.

terraform {
  required_providers {
    kubernetes = { source = "hashicorp/kubernetes" }
  }
}

variable "namespace" { type = string }
variable "env" { type = string }
variable "quota" {
  type = object({
    cpu_demande    = string
    memoire_limite = string
    stockage       = string
    nb_pvc         = number
    nb_pods        = number
  })
}

resource "kubernetes_namespace_v1" "ns" {
  metadata {
    name = var.namespace
    labels = {
      "velocite.fr/env" = var.env
      # Pod Security : le namespace refuse (enforce) et signale (warn) tout
      # pod trop privilégié (root, capacités, escalade, dossier de l'hôte).
      "pod-security.kubernetes.io/enforce" = "restricted"
      "pod-security.kubernetes.io/warn"    = "restricted"
    }
  }
}

# Le plafond de ce que tous les pods du namespace peuvent demander ensemble.
resource "kubernetes_resource_quota_v1" "plafonds" {
  metadata {
    name      = "plafonds"
    namespace = kubernetes_namespace_v1.ns.metadata[0].name
  }
  spec {
    hard = {
      "requests.cpu"           = var.quota.cpu_demande
      "limits.memory"          = var.quota.memoire_limite
      "requests.storage"       = var.quota.stockage
      "persistentvolumeclaims" = var.quota.nb_pvc
      "pods"                   = var.quota.nb_pods
    }
  }
}

# Les valeurs par défaut d'un conteneur qui ne déclare rien. Nécessaire avec
# un quota : sans valeurs, le quota ne sait pas compter le pod et le refuse.
resource "kubernetes_limit_range_v1" "defauts" {
  metadata {
    name      = "defauts"
    namespace = kubernetes_namespace_v1.ns.metadata[0].name
  }
  spec {
    limit {
      type = "Container"
      default = { # la limite
        cpu    = "500m"
        memory = "256Mi"
      }
      default_request = { # la réservation
        cpu    = "50m"
        memory = "64Mi"
      }
    }
  }
}

# Tout est fermé : tous les pods (sélecteur vide), en entrée et en sortie,
# sans aucune règle d'ouverture.
resource "kubernetes_network_policy_v1" "tout_refuser" {
  metadata {
    name      = "tout-refuser"
    namespace = kubernetes_namespace_v1.ns.metadata[0].name
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
  }
}

# Seule exception commune : la résolution des noms. Un seul bloc "to" avec les
# deux sélecteurs : le namespace kube-system ET les pods kube-dns.
resource "kubernetes_network_policy_v1" "dns" {
  metadata {
    name      = "autoriser-dns"
    namespace = kubernetes_namespace_v1.ns.metadata[0].name
  }
  spec {
    pod_selector {}
    policy_types = ["Egress"]
    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "kube-system" }
        }
        pod_selector {
          match_labels = { "k8s-app" = "kube-dns" }
        }
      }
      ports {
        port     = "53"
        protocol = "UDP"
      }
      ports {
        port     = "53"
        protocol = "TCP"
      }
    }
  }
}

output "namespace" {
  value = kubernetes_namespace_v1.ns.metadata[0].name
}
