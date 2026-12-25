#!/usr/bin/env bash
# Run once in Google Cloud Shell with the approved project ID. Create-only by design.
set -euo pipefail

if [[ $# != 1 || ! ${1-} =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
  echo 'Usage: bash setup-google.sh PROJECT_ID' >&2
  exit 2
fi
project=$1
account=nags-play-internal
email="$account@$project.iam.gserviceaccount.com"
pool=nags-android-internal
provider=github-android
repo_id=1273684766
owner_id=76215356

gcloud services enable --project="$project" \
  iam.googleapis.com cloudresourcemanager.googleapis.com iamcredentials.googleapis.com \
  sts.googleapis.com androidpublisher.googleapis.com
number=$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')
[[ "$number" =~ ^[1-9][0-9]+$ ]] || { echo 'Unable to verify the project number.' >&2; exit 1; }
pool_path="projects/$number/locations/global/workloadIdentityPools/$pool"

# Never grant a binding on an existing account or in a pre-existing pool.
existing=$(gcloud iam service-accounts list --project="$project" --filter="email=$email" --format='value(email)')
if [[ -n "$existing" ]]; then
  echo 'The Play account already exists. Check the existing setup before proceeding.' >&2
  exit 1
fi
gcloud iam workload-identity-pools create "$pool" --project="$project" --location=global \
  --display-name='NAGS Android internal'
gcloud iam service-accounts create "$account" --project="$project" \
  --display-name='NAGS Play internal testing'

# The normal caller is CI on main. A manual run must originate in the Android workflow itself.
condition="assertion.repository_owner_id == '$owner_id' &&
  assertion.repository_id == '$repo_id' &&
  assertion.ref == 'refs/heads/main' &&
  assertion.environment == 'play-internal' &&
  (
    (assertion.event_name == 'push' &&
     assertion.workflow_ref == assertion.repository + '/.github/workflows/ci.yml@refs/heads/main' &&
     assertion.job_workflow_ref == assertion.repository + '/.github/workflows/android-internal.yml@refs/heads/main') ||
    (assertion.event_name == 'workflow_dispatch' &&
     assertion.workflow_ref == assertion.repository + '/.github/workflows/android-internal.yml@refs/heads/main')
  )"
gcloud iam workload-identity-pools providers create-oidc "$provider" \
  --project="$project" --location=global --workload-identity-pool="$pool" \
  --issuer-uri=https://token.actions.githubusercontent.com \
  --attribute-mapping='google.subject=assertion.sub,attribute.repository_id=assertion.repository_id' \
  --attribute-condition="$condition"

# New service accounts can take time to propagate.
for attempt in {1..12}; do
  if gcloud iam service-accounts describe "$email" --project="$project" >/dev/null 2>&1; then break; fi
  if [[ $attempt == 12 ]]; then echo 'Account not visible yet. Check IAM before continuing.' >&2; exit 1; fi
  sleep 5
done
gcloud iam service-accounts add-iam-policy-binding "$email" --project="$project" \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/$pool_path/attribute.repository_id/$repo_id" >/dev/null

printf 'GOOGLE_WORKLOAD_IDENTITY_PROVIDER=%s/providers/%s\n' "$pool_path" "$provider"
printf 'GOOGLE_PLAY_SERVICE_ACCOUNT=%s\n' "$email"
