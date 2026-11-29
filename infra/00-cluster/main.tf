# ---------------------------------------------------------------------------
# Couche 00 - le cluster.
#
# Compute : un control-plane et des workers (des conteneurs Docker, ici).
# Réseau  : sous-réseaux des pods et des services, ports publiés sur le poste.
# Stockage : la classe de stockage "standard" de kind (local-path), utilisée
#            par les volumes persistants des bases.
#
# Cette couche change rarement. La détruire détruit tout ce qui est au-dessus.
# ---------------------------------------------------------------------------

resource "kind_cluster" "velocite" {
  # 1. Le nom et l'image des noeuds viennent des variables : l'image fixe la
  #    version de Kubernetes, épinglée par digest.
  name       = var.nom_cluster
  node_image = var.image_noeud

  # 2. OpenTofu ne rend la main que quand le cluster répond.
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    # 3. Les adresses internes : une plage pour les pods, une pour les Services.
    networking {
      pod_subnet     = "10.244.0.0/16"
      service_subnet = "10.96.0.0/12"
    }

    # 4. Le control-plane publie chaque port de var.ports_exposes sur le
    #    poste, et seulement sur 127.0.0.1 : rien n'est ouvert au réseau.
    node {
      role = "control-plane"

      dynamic "extra_port_mappings" {
        for_each = var.ports_exposes
        content {
          container_port = extra_port_mappings.value.node_port
          host_port      = extra_port_mappings.value.port_poste
          listen_address = "127.0.0.1"
          protocol       = "TCP"
        }
      }
    }

    # 5. Autant de workers que var.nb_workers : for_each attend une liste,
    #    range(n) en fabrique une de n éléments.
    dynamic "node" {
      for_each = range(var.nb_workers)
      content {
        role = "worker"
        labels = {
          "velocite.fr/pool" = "applicatif"
        }
      }
    }
  }
}
