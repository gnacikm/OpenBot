# Runs offline against a mocked Google provider: no project, no credentials, nothing created.
#   terraform init -backend=false && terraform test

mock_provider "google" {
  override_data {
    target = data.google_project.this
    values = {
      number = "123456789"
    }
  }
}

variables {
  project_id           = "example-project"
  region               = "europe-west2"
  image                = "copilotkit/openbot:v1.2.24"
  initial_admin_emails = ["admin@example.com"]
  env                  = { GOOGLE_OAUTH_CLIENT_ID = "client-id" }
  secret_env           = { GOOGLE_OAUTH_CLIENT_SECRET = "google-oauth-client-secret" }
}

run "server_is_told_its_own_address_and_gets_every_secret" {
  command = apply

  assert {
    condition     = output.url == "https://openbot-123456789.europe-west2.run.app"
    error_message = "The default public URL must be the service's run.app address."
  }

  assert {
    condition = alltrue([
      for name in ["BETTER_AUTH_URL", "TRUSTED_ORIGINS"] :
      one([for e in google_cloud_run_v2_service.openbot.template[0].containers[0].env : e.value if e.name == name]) == output.url
    ])
    error_message = "BETTER_AUTH_URL and TRUSTED_ORIGINS must both be the public URL, or sign-in fails."
  }

  assert {
    condition = alltrue([
      for name in ["DATABASE_URL", "KEY_ENCRYPTION_KEY", "BETTER_AUTH_SECRET", "GOOGLE_OAUTH_CLIENT_SECRET"] :
      length([for e in google_cloud_run_v2_service.openbot.template[0].containers[0].env : e if e.name == name && length(e.value_source) == 1]) == 1
    ])
    error_message = "Every secret must reach the container from Secret Manager, not as a plain value."
  }

  assert {
    condition     = length(google_secret_manager_secret_iam_member.openbot) == 4
    error_message = "The service account must be able to read exactly the secrets it is given."
  }

  assert {
    condition     = output.image == "europe-west2-docker.pkg.dev/example-project/openbot-ghcr/copilotkit/openbot:v1.2.24"
    error_message = "The image must be pulled through the Artifact Registry proxy for ghcr.io."
  }
}

run "custom_domain_overrides_the_run_app_address" {
  command = apply

  variables {
    public_url = "https://openbot.example.com"
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_service.openbot.template[0].containers[0].env : e.value if e.name == "BETTER_AUTH_URL"]) == "https://openbot.example.com"
    error_message = "A custom domain must replace the run.app address."
  }
}

run "an_unpinned_image_is_refused" {
  command = plan

  variables {
    image = "copilotkit/openbot"
  }

  expect_failures = [var.image]
}
