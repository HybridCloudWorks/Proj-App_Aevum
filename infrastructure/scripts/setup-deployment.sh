#!/usr/bin/env bash
# Lets GitHub Actions deploy Aevum's backend, without any stored key. Run it once,
# in Google Cloud Shell, as an owner of the project:
#
#   infrastructure/scripts/setup-deployment.sh aevum-heritage
#
# It is safe to run again. It creates:
#   - a private bucket for the Terraform state
#   - "aevum-plan", which can look at settings but not at family data
#   - "aevum-deploy", which can change the backend
# Google accepts them only from this repository's main branch, and "aevum-deploy"
# only from the "production" environment, where GitHub waits for an approval.
set -euo pipefail

project="${1:?usage: setup-deployment.sh <Firebase project ID>}"
# GitHub's permanent number for HybridCloudWorks/Proj-App_Aevum. A name can be
# given up and taken by somebody else, a number can't.
repository_id="1154997995"
region="us-central1"
state_bucket="${project}-tfstate"

gcloud config set project "$project" --quiet
project_number="$(gcloud projects describe "$project" --format='value(projectNumber)')"

echo "== Services"
gcloud services enable --quiet \
  iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
  cloudresourcemanager.googleapis.com serviceusage.googleapis.com \
  storage.googleapis.com firebaserules.googleapis.com firestore.googleapis.com \
  firebasestorage.googleapis.com firebase.googleapis.com

echo "== Terraform state bucket"
if ! gcloud storage buckets describe "gs://$state_bucket" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://$state_bucket" --location="$region" \
    --uniform-bucket-level-access --public-access-prevention
fi
gcloud storage buckets update "gs://$state_bucket" --versioning --quiet

echo "== Identities"
account() {
  local name="$1" title="$2"
  local email="$name@$project.iam.gserviceaccount.com"
  if ! gcloud iam service-accounts describe "$email" >/dev/null 2>&1; then
    gcloud iam service-accounts create "$name" --display-name="$title"
    sleep 10 # A new account takes a moment before it can be given a role.
  fi
}
account aevum-plan "Aevum: looks at the backend's settings"
account aevum-deploy "Aevum: deploys the backend"

# A condition starts with ^|^, which tells gcloud to split it at | and not at commas.
grant() {
  local name="$1" role="$2" condition="${3:-None}"
  gcloud projects add-iam-policy-binding "$project" --quiet --format=none \
    --member="serviceAccount:$name@$project.iam.gserviceaccount.com" \
    --role="$role" --condition="$condition"
}

# Settings only. None of these roles can read a photo or a Firestore document.
for role in \
  roles/browser \
  roles/iam.securityReviewer \
  roles/iam.serviceAccountViewer \
  roles/serviceusage.serviceUsageConsumer \
  roles/cloudfunctions.viewer \
  roles/storage.bucketViewer \
  roles/firebaserules.viewer; do
  grant aevum-plan "$role"
done
# Terraform compares the uploaded function source, which is no family data.
grant aevum-plan roles/storage.objectViewer \
  "^|^title=function-source-only|expression=resource.name.startsWith(\"projects/_/buckets/${project}-uploads-temp/\")"
gcloud storage buckets add-iam-policy-binding "gs://$state_bucket" --format=none \
  --member="serviceAccount:aevum-plan@$project.iam.gserviceaccount.com" \
  --role=roles/storage.objectViewer

for role in \
  roles/browser \
  roles/serviceusage.serviceUsageAdmin \
  roles/storage.admin \
  roles/iam.serviceAccountAdmin \
  roles/iam.serviceAccountUser \
  roles/cloudfunctions.admin \
  roles/run.admin \
  roles/eventarc.admin \
  roles/firebaserules.admin \
  roles/firebasestorage.viewer \
  roles/firebase.viewer \
  roles/datastore.indexAdmin; do
  grant aevum-deploy "$role"
done
# It may hand out only the roles that the functions need, so it can't make itself
# or anybody else an owner.
grant aevum-deploy roles/resourcemanager.projectIamAdmin \
  "^|^title=function-roles-only|expression=api.getAttribute(\"iam.googleapis.com/modifiedGrantsByRole\", []).hasOnly([\"roles/run.invoker\", \"roles/eventarc.eventReceiver\", \"roles/pubsub.publisher\", \"roles/datastore.user\"])"

echo "== Trust in this repository"
trust() {
  local name="$1" condition="$2"
  if ! gcloud iam workload-identity-pools describe "$name" --location=global >/dev/null 2>&1; then
    gcloud iam workload-identity-pools create "$name" --location=global --display-name="$name"
  fi
  local action=create-oidc
  if gcloud iam workload-identity-pools providers describe github \
    --location=global --workload-identity-pool="$name" >/dev/null 2>&1; then
    action=update-oidc
  fi
  gcloud iam workload-identity-pools providers "$action" github \
    --location=global --workload-identity-pool="$name" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub" \
    --attribute-condition="$condition"
  gcloud iam service-accounts add-iam-policy-binding \
    "$name@$project.iam.gserviceaccount.com" --quiet --format=none \
    --role=roles/iam.workloadIdentityUser \
    --member="principalSet://iam.googleapis.com/projects/$project_number/locations/global/workloadIdentityPools/$name/*"
}
from_main="assertion.repository_id == '$repository_id' && assertion.ref == 'refs/heads/main'"
trust aevum-plan "$from_main"
trust aevum-deploy "$from_main && assertion.environment == 'production'"

echo
echo "== What is already in the project"
echo "Terraform knows none of this yet. If the first plan wants to create something"
echo "listed here, import it first (docs/release/releasing.md)."
gcloud storage buckets list --format='value(name)' | sed 's/^/  bucket: /'
gcloud functions list --format='value(name)' 2>/dev/null | sed 's/^/  function: /' || true

cat <<DONE

== Done. Add these in GitHub: Settings, Secrets and variables, Actions, Variables.

  GCP_PROJECT_ID           $project
  GCP_PROJECT_NUMBER       $project_number
  TF_STATE_BUCKET          $state_bucket
  FIREBASE_STORAGE_BUCKET  $project.firebasestorage.app
DONE
