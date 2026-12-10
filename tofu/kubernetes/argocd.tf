resource "helm_release" "argocd" {
  depends_on = [
    kubernetes_secret.this
  ]
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.4"
  namespace        = "argocd"
  create_namespace = true
  values = [
    templatefile("${path.module}/config/argocd-values.yaml.tftpl", {
      domain = var.environment == "prod" ? "argocd.bhamm-lab.com" : "argocd.dev.bhamm-lab.com"
    })
  ]
  wait = true
}

locals {
  argocd_repo_url = "https://codeberg.org/blake-hamm/bhamm-lab.git"

  # One root Application per layer, each independent of the others: there is no
  # sync-wave nesting any more, so any single root can be re-pointed at a
  # branch on its own. Layer ordering is enforced inside the cluster instead,
  # by the PreSync health-gate hook each downstream root carries in its own
  # manifests (kubernetes/manifests/core/health-gate-*.yaml and
  # apps/health-gate-prod.yaml) — that hook polls the upstream root and fails
  # the sync while it is not Healthy/Synced.
  #
  # The retry block is identical on every root on purpose: a root ported
  # without one gets a single sync attempt and cannot ride out a first-boot
  # race (CRDs and operators from an upstream layer land asynchronously).
  root_specs = {
    base = {
      path                  = "kubernetes/manifests/base"
      target_revision       = var.base_branch_name
      destination_namespace = "argocd"
      sync_options          = []
      ignore_differences    = null
    }
    core = {
      path                  = "kubernetes/manifests/core"
      target_revision       = var.core_branch_name
      destination_namespace = "argo"
      sync_options          = []
      ignore_differences    = null
    }
    apps = {
      path                  = "kubernetes/manifests/apps"
      target_revision       = var.apps_branch_name
      destination_namespace = "argo"
      sync_options          = ["RespectIgnoreDifferences=true", "ServerSideApply=true"]
      ignore_differences = [
        {
          group        = "apps"
          kind         = "Deployment"
          namespace    = "models"
          jsonPointers = ["/spec/replicas"]
        },
      ]
    }
  }

  # apps is prod-only: nothing under kubernetes/manifests/apps is rendered for
  # the test cluster, so there is no test-apps root to point anywhere.
  roots = {
    for name, spec in local.root_specs : name => spec
    if name != "apps" || var.environment == "prod"
  }
}

resource "kubectl_manifest" "root" {
  for_each   = local.roots
  depends_on = [helm_release.argocd]

  yaml_body = yamlencode({
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata = {
      name      = "${var.environment}-${each.key}"
      namespace = "argocd"
    }
    spec = merge(
      {
        project = "default"
        source = {
          repoURL        = local.argocd_repo_url
          targetRevision = each.value.target_revision
          path           = each.value.path
          directory = {
            recurse = true
            include = "{**all.yaml,**${var.environment}.yaml}"
          }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = each.value.destination_namespace
        }
        syncPolicy = {
          syncOptions = concat(
            ["ApplyOutOfSyncOnly=true", "PruneLast=true"],
            each.value.sync_options,
          )
          automated = {
            prune    = true
            selfHeal = true
          }
          retry = {
            limit   = 10
            refresh = true
            backoff = {
              duration    = "5s"
              factor      = 2
              maxDuration = "10m"
            }
          }
        }
      },
      each.value.ignore_differences == null ? {} : {
        ignoreDifferences = each.value.ignore_differences
      },
    )
  })
}
