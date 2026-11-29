# Trois sorties, lues par les couches suivantes et par vous (tofu output).

output "contexte_kubectl" {
  description = "Le contexte kubectl du cluster : kind- suivi de son nom."
  value       = "kind-${kind_cluster.velocite.name}"
}

output "endpoint" {
  description = "L'adresse de l'API Kubernetes."
  value       = kind_cluster.velocite.endpoint
}

output "kubeconfig_path" {
  description = "Le fichier kubeconfig écrit par kind (ignoré par Git : il donne les droits d'administration)."
  value       = kind_cluster.velocite.kubeconfig_path
}
