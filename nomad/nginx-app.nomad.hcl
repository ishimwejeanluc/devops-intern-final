# Nomad job for the devops-intern-final NGINX application.
#
# Deploys the image that CI publishes to GHCR. The tag is a full commit
# SHA so every deployment is traceable to one commit; "latest" is
# rejected on purpose.
#
#   nomad job validate nomad/nginx-app.nomad.hcl
#   nomad job plan     -var "image_tag=<commit-sha>" nomad/nginx-app.nomad.hcl
#   nomad job run      -var "image_tag=<commit-sha>" nomad/nginx-app.nomad.hcl

variable "image_repo" {
  type        = string
  description = "Container image repository published by CI."
  default     = "ghcr.io/ishimwejeanluc/devops-intern-final"
}

variable "image_tag" {
  type        = string
  description = "Image tag to deploy: the full 40-character commit SHA published by CI."
  # Merge of PR #1 into main, published by CI run #5.
  default = "44412146f97e1adafe7046f3a4b0de8a20ff574e"

  # Nomad only allows plain comparisons in variable validation (functions
  # such as regex() or length() are not available here), so this rule
  # rejects the two unsafe values instead of matching the SHA format.
  validation {
    condition     = var.image_tag != "latest" && var.image_tag != ""
    error_message = "The image_tag must be a commit SHA published by CI, not \"latest\" or empty."
  }
}

job "nginx-app" {
  datacenters = ["dc1"]
  type        = "service"

  # Rolling deployment: replace one allocation at a time, and only count it
  # as healthy once its Consul checks pass for 10s. An allocation that is
  # not healthy within 2m is unhealthy; if the deployment makes no progress
  # for 3m it fails and Nomad reverts to the last stable job version.
  #
  # canary = 1: with count = 1, a plain rolling update stops the old
  # allocation before starting the new one (observed: /healthz went down
  # during the update). A canary starts the new version next to the old one;
  # it is promoted automatically once healthy, and only then is the old
  # allocation stopped. If the canary never becomes healthy, the old
  # allocation keeps serving and the deployment is reverted.
  update {
    max_parallel      = 1
    canary            = 1
    auto_promote      = true
    health_check      = "checks"
    min_healthy_time  = "10s"
    healthy_deadline  = "2m"
    progress_deadline = "3m"
    auto_revert       = true
  }

  group "web" {
    count = 1

    # On stop/update, deregister from Consul first and wait 5s before
    # stopping the container, so clients stop being sent to it.
    shutdown_delay = "5s"

    network {
      # Dynamic host port (chosen by Nomad) forwarded to container port 8080.
      port "http" {
        to = 8080
      }
    }

    service {
      name     = "nginx-app"
      provider = "consul"
      port     = "http"
      tags     = ["nginx", "web"]

      check {
        name     = "nginx-app-healthz"
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "2s"
      }
    }

    # Restart the task in place up to 2 times within 30 minutes. After that
    # the allocation is marked failed and the reschedule policy takes over.
    restart {
      attempts = 2
      interval = "30m"
      delay    = "15s"
      mode     = "fail"
    }

    # Place a failed allocation again (on any eligible node), backing off
    # exponentially from 30s up to 10m between attempts.
    reschedule {
      delay          = "30s"
      delay_function = "exponential"
      max_delay      = "10m"
      unlimited      = true
    }

    task "nginx" {
      driver = "docker"

      config {
        image = "${var.image_repo}:${var.image_tag}"
        ports = ["http"]

        # Docker label used by Promtail (monitoring/promtail-config.yaml)
        # to find this container and to set the "service" log label.
        labels {
          service = "nginx-app"
        }
      }

      resources {
        cpu    = 100 # MHz
        memory = 64  # MB
      }
    }
  }
}
