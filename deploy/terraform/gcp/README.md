# OpenBot on Google Cloud Run

Deploys the one OpenBot container ([docs/deployment.md](../../../docs/deployment.md)) to Cloud Run,
with a private Cloud SQL for PostgreSQL 17 database.

| Resource | Why |
| --- | --- |
| Cloud Run service (gen2, 2 vCPU, 4 GiB, min 1 instance, CPU always on) | The server does scheduled work in-process, so it must not scale to zero or be throttled between requests |
| Artifact Registry remote repository for `ghcr.io` | Cloud Run cannot pull from ghcr.io directly |
| Cloud SQL PostgreSQL 17, private IP only, TLS required, PITR backups | Cloud Run has no disk for `EMBEDDED_POSTGRES` |
| VPC, subnet, private services access | Direct VPC egress from Cloud Run to Cloud SQL; internet traffic leaves directly |
| Secret Manager: `DATABASE_URL`, `KEY_ENCRYPTION_KEY`, `BETTER_AUTH_SECRET` | Generated here; your own secrets are referenced by ID, never passed through Terraform |
| Service account | Reads only the secrets it is given |

Not included (YAGNI): artifacts bucket, custom domain mapping, load balancer, CI. Add them when needed.

## Deploy

1. Create, in the project, a GCS bucket for state and the Secret Manager secrets you reference in
   `secret_env` (OAuth client secret, Intelligence key, model key).
2. Configure:

   ```sh
   cp terraform.tfvars.example terraform.tfvars   # fill it in
   terraform init -backend-config="bucket=<state-bucket>" -backend-config="prefix=openbot"
   terraform apply
   ```

3. Register `<url>/api/auth/callback/<provider>` (the `url` output) with your identity provider.

The first start runs the migrations; the startup probe allows five minutes for it.

## Notes

- **State holds generated secrets** (database password, encryption key). Keep the state bucket
  private, with versioning on.
- **Pin the image** to a release tag or digest; `image` refuses an unpinned value. Upgrading is
  changing it and applying.
- **`deletion_protection`** is on by default for the database and the service. Set it to `false` and
  apply before `terraform destroy`.
- **More than one instance** works, but each has its own browser, so a Bot's logins stay on one
  instance. Session affinity is on.

## Test

Offline, against a mocked provider:

```sh
terraform init -backend=false
terraform test
```
