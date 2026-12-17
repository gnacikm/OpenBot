terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial configuration: pass the bucket at init, so no environment is hard-coded here.
  #   terraform init -backend-config="bucket=<state-bucket>" -backend-config="prefix=openbot"
  backend "gcs" {}
}

provider "google" {
  project = var.project_id
  region  = var.region

  default_labels = {
    app        = "openbot"
    managed-by = "terraform"
  }
}
