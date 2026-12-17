data "google_project" "this" {
  project_id = var.project_id
}

locals {
  # Cloud Run's deterministic URL, known before the service exists, so the server can be told its
  # own address (OAuth callbacks, trusted origins) in the same apply.
  public_url = coalesce(var.public_url, "https://${var.name}-${data.google_project.this.number}.${var.region}.run.app")

  image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.ghcr.repository_id}/${var.image}"

  env = merge(var.env, {
    BETTER_AUTH_URL      = local.public_url
    TRUSTED_ORIGINS      = local.public_url
    INITIAL_ADMIN_EMAILS = join(",", var.initial_admin_emails)
  })

  # Generated here. Keys are a literal set so they can drive for_each.
  generated_secret_names = toset(["DATABASE_URL", "KEY_ENCRYPTION_KEY", "BETTER_AUTH_SECRET"])
  generated_secret_values = {
    DATABASE_URL       = "postgres://${google_sql_user.openbot.name}:${random_password.db.result}@${google_sql_database_instance.openbot.private_ip_address}:5432/${google_sql_database.openbot.name}?sslmode=require"
    KEY_ENCRYPTION_KEY = random_bytes.key_encryption_key.base64
    BETTER_AUTH_SECRET = random_password.better_auth_secret.result
  }

  secret_env = merge(
    var.secret_env,
    { for k, s in google_secret_manager_secret.generated : k => s.secret_id },
  )
}

# --- APIs -------------------------------------------------------------------------------------

resource "google_project_service" "this" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "compute.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "servicenetworking.googleapis.com",
    "sqladmin.googleapis.com",
  ])

  service            = each.key
  disable_on_destroy = false
}

# --- Image: Cloud Run cannot pull from ghcr.io directly, so proxy it through Artifact Registry --

resource "google_artifact_registry_repository" "ghcr" {
  location      = var.region
  repository_id = "${var.name}-ghcr"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "ghcr.io"
    docker_repository {
      custom_repository {
        uri = "https://ghcr.io"
      }
    }
  }

  depends_on = [google_project_service.this]
}

# --- Network: private path from Cloud Run to Cloud SQL ------------------------------------------

resource "google_compute_network" "openbot" {
  name                    = var.name
  auto_create_subnetworks = false

  depends_on = [google_project_service.this]
}

resource "google_compute_subnetwork" "run" {
  name          = "${var.name}-run"
  network       = google_compute_network.openbot.id
  region        = var.region
  ip_cidr_range = "10.8.0.0/26"
}

resource "google_compute_global_address" "private_services" {
  name          = "${var.name}-private-services"
  network       = google_compute_network.openbot.id
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 20
}

resource "google_service_networking_connection" "private_services" {
  network                 = google_compute_network.openbot.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_services.name]
  deletion_policy         = "ABANDON"
}

# --- Database: PostgreSQL 17 (pgvector available), private IP only, TLS required ----------------

resource "random_id" "db_suffix" {
  byte_length = 2
}

resource "google_sql_database_instance" "openbot" {
  # Cloud SQL names cannot be reused for a week after deletion, hence the suffix.
  name                = "${var.name}-${random_id.db_suffix.hex}"
  region              = var.region
  database_version    = "POSTGRES_17"
  deletion_protection = var.deletion_protection

  settings {
    edition           = "ENTERPRISE"
    tier              = var.db_tier
    availability_type = var.db_availability_type
    disk_autoresize   = true

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.openbot.id
      ssl_mode        = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }
  }

  depends_on = [google_service_networking_connection.private_services]
}

resource "google_sql_database" "openbot" {
  name     = "openbot"
  instance = google_sql_database_instance.openbot.name
}

resource "random_password" "db" {
  length  = 32
  special = false # goes into a URL unescaped
}

# A built-in Cloud SQL user is in cloudsqlsuperuser, so the server's first migration can create
# the `vector` extension and own it, as docs/deployment.md requires.
resource "google_sql_user" "openbot" {
  name     = "openbot"
  instance = google_sql_database_instance.openbot.name
  password = random_password.db.result
}

# --- Secrets ------------------------------------------------------------------------------------

resource "random_bytes" "key_encryption_key" {
  length = 32
}

resource "random_password" "better_auth_secret" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "generated" {
  for_each = local.generated_secret_names

  secret_id = "${var.name}-${replace(lower(each.key), "_", "-")}"
  replication {
    auto {}
  }

  depends_on = [google_project_service.this]
}

resource "google_secret_manager_secret_version" "generated" {
  for_each = local.generated_secret_names

  secret      = google_secret_manager_secret.generated[each.key].id
  secret_data = local.generated_secret_values[each.key]
}

# --- Identity: the service reads its own secrets and nothing else -------------------------------

resource "google_service_account" "openbot" {
  account_id   = var.name
  display_name = "OpenBot Cloud Run"
}

resource "google_secret_manager_secret_iam_member" "openbot" {
  for_each = local.secret_env

  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.openbot.member
}

# --- Cloud Run ----------------------------------------------------------------------------------

resource "google_cloud_run_v2_service" "openbot" {
  name                = var.name
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = var.deletion_protection

  # OpenBot does its own sign-in, so the URL is public.
  invoker_iam_disabled = true

  template {
    service_account       = google_service_account.openbot.email
    execution_environment = "EXECUTION_ENVIRONMENT_GEN2" # full Linux kernel; Chromium is sensitive to gVisor
    timeout               = "3600s"                      # the live screen holds long connections
    session_affinity      = true                         # a Bot's logins live in one instance's browser

    scaling {
      # The server fires routines and sweeps attachments in-process, so one instance stays up.
      min_instance_count = 1
      max_instance_count = var.max_instances
    }

    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"
      network_interfaces {
        network    = google_compute_network.openbot.id
        subnetwork = google_compute_subnetwork.run.id
      }
    }

    containers {
      image = local.image

      ports {
        container_port = 3001
      }

      resources {
        limits = {
          cpu    = var.cpu
          memory = var.memory
        }
        cpu_idle          = false # background work needs CPU outside requests
        startup_cpu_boost = true
      }

      dynamic "env" {
        for_each = local.env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.secret_env
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value
              version = "latest"
            }
          }
        }
      }

      # Migrations run at start, so allow up to five minutes before the first healthy answer.
      startup_probe {
        http_get {
          path = "/health"
        }
        period_seconds    = 10
        timeout_seconds   = 5
        failure_threshold = 30
      }

      liveness_probe {
        http_get {
          path = "/health"
        }
        period_seconds  = 30
        timeout_seconds = 5
      }
    }
  }

  depends_on = [
    google_secret_manager_secret_iam_member.openbot,
    google_secret_manager_secret_version.generated,
  ]
}
