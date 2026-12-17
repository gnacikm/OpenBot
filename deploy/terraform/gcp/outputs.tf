output "url" {
  description = "Where people reach OpenBot. Register <url>/api/auth/callback/<provider> with your identity provider."
  value       = local.public_url
}

output "service_name" {
  description = "Cloud Run service name."
  value       = google_cloud_run_v2_service.openbot.name
}

output "image" {
  description = "Image Cloud Run pulls, through the Artifact Registry proxy."
  value       = local.image
}

output "database_instance" {
  description = "Cloud SQL instance name."
  value       = google_sql_database_instance.openbot.name
}
