#!/usr/bin/env bash
# Sets up Google Cloud for Saarthi. Run in Cloud Shell (works from a phone browser):
#
#   bash <(curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/ops/gcp/bootstrap.sh) OWNER/REPO [machine-type]
#
# Safe to run again: every step looks first and only creates what is missing. DRY_RUN=1 prints every gcloud
# command without running it. Optional: PROJECT, REGION, ZONE, OPEN_WEB=1 (opens ports 80/443 for a domain).
set -uo pipefail

REPO="${1:-}"
MACHINE="${2:-e2-standard-4}"
DRY_RUN="${DRY_RUN:-}"
REGION="${REGION:-asia-south1}"
ZONE="${ZONE:-asia-south1-b}"
VM=saarthi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo .)"

if ! [[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "usage: bootstrap.sh <github-owner/repo> [machine-type]"; exit 2
fi

n=0
step() { n=$((n + 1)); printf '\n[%d] %s\n' "$n" "$*"; }
ok() { echo "    ok"; }
# Runs a command; on failure names it and stops.
run() {
  if [ -n "$DRY_RUN" ]; then printf '    + %s\n' "$*"; return 0; fi
  "$@" || { printf '\n    FAILED: %s\n' "$*"; exit 1; }
}
# True when the thing exists (always false in a dry run, so every create is shown).
have() { [ -z "$DRY_RUN" ] && "$@" >/dev/null 2>&1; }

if [ -n "$DRY_RUN" ]; then
  PROJECT="${PROJECT:-demo-project}"; NUMBER=123456789012
else
  PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
  [ -n "$PROJECT" ] || { echo "No project selected. Run: gcloud config set project <project-id>"; exit 1; }
  NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')" || exit 1
  err="$(mktemp)"
  billing="$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)' 2>"$err")" \
    || { echo "Could not check billing on project $PROJECT:"; tail -3 "$err"; exit 1; }
  if [ "$billing" != "True" ]; then
    echo "Billing is not active on project $PROJECT. Finish activating the free trial first, then run this again."; exit 1
  fi
fi
DEPLOYER="deployer@$PROJECT.iam.gserviceaccount.com"
VMSA="saarthi-vm@$PROJECT.iam.gserviceaccount.com"
BUCKET="$PROJECT-saarthi-backups"
echo "Project $PROJECT ($NUMBER), repository $REPO, VM $VM ($MACHINE) in $ZONE${DRY_RUN:+  [dry run]}"

step "Turn on the Google Cloud services"
run gcloud services enable compute.googleapis.com iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
  cloudresourcemanager.googleapis.com serviceusage.googleapis.com oslogin.googleapis.com iap.googleapis.com \
  storage.googleapis.com aiplatform.googleapis.com logging.googleapis.com monitoring.googleapis.com --project "$PROJECT"
if [ -z "$DRY_RUN" ]; then
  # A new project's default network can appear a little after Compute Engine is turned on; the steps below need it.
  for _ in $(seq 1 30); do have gcloud compute networks describe default --project "$PROJECT" && break; sleep 10; done
  have gcloud compute networks describe default --project "$PROJECT" \
    || { echo "    The project has no network called default yet. Wait a few minutes, then run this again."; exit 1; }
fi
ok

step "Service accounts: deployer (used by GitHub) and saarthi-vm (the VM's own identity)"
for sa in deployer saarthi-vm; do
  have gcloud iam service-accounts describe "$sa@$PROJECT.iam.gserviceaccount.com" --project "$PROJECT" \
    || { run gcloud iam service-accounts create "$sa" --display-name "$sa" --project "$PROJECT"; [ -n "$DRY_RUN" ] || sleep 15; }
done
for role in roles/compute.osAdminLogin roles/iap.tunnelResourceAccessor roles/compute.viewer roles/serviceusage.serviceUsageConsumer; do
  run gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$DEPLOYER" --role "$role" --condition=None --quiet
done
for role in roles/logging.logWriter roles/monitoring.metricWriter roles/aiplatform.user; do
  run gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$VMSA" --role "$role" --condition=None --quiet
done
run gcloud iam service-accounts add-iam-policy-binding "$VMSA" --member "serviceAccount:$DEPLOYER" \
  --role roles/iam.serviceAccountUser --project "$PROJECT" --quiet
ok

step "GitHub may sign in as deployer: only this repository, only the main branch (no key files)"
REPO_ID=""
[ -n "$DRY_RUN" ] || REPO_ID="$(curl -fsS "https://api.github.com/repos/$REPO" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' 2>/dev/null || true)"
if [ -n "$REPO_ID" ]; then
  CONDITION="assertion.repository_id=='$REPO_ID' && assertion.ref=='refs/heads/main'"
  MEMBER_ATTR="attribute.repository_id/$REPO_ID"
else
  [ -n "$DRY_RUN" ] && REPO_ID=1234567 || echo "    (could not read the repository id; restricting by name instead)"
  CONDITION="assertion.repository=='$REPO' && assertion.ref=='refs/heads/main'"
  MEMBER_ATTR="attribute.repository/$REPO"
  [ -n "$DRY_RUN" ] && { CONDITION="assertion.repository_id=='$REPO_ID' && assertion.ref=='refs/heads/main'"; MEMBER_ATTR="attribute.repository_id/$REPO_ID"; }
fi
MAPPING="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_id=assertion.repository_id,attribute.ref=assertion.ref"
have gcloud iam workload-identity-pools describe github --location global --project "$PROJECT" \
  || run gcloud iam workload-identity-pools create github --location global --display-name GitHub --project "$PROJECT"
if have gcloud iam workload-identity-pools providers describe github --workload-identity-pool github --location global --project "$PROJECT"; then
  run gcloud iam workload-identity-pools providers update-oidc github --workload-identity-pool github --location global \
    --attribute-mapping "$MAPPING" --attribute-condition "$CONDITION" --project "$PROJECT"
else
  run gcloud iam workload-identity-pools providers create-oidc github --workload-identity-pool github --location global \
    --issuer-uri https://token.actions.githubusercontent.com --attribute-mapping "$MAPPING" \
    --attribute-condition "$CONDITION" --project "$PROJECT"
fi
run gcloud iam service-accounts add-iam-policy-binding "$DEPLOYER" --role roles/iam.workloadIdentityUser \
  --member "principalSet://iam.googleapis.com/projects/$NUMBER/locations/global/workloadIdentityPools/github/$MEMBER_ATTR" \
  --project "$PROJECT" --quiet
ok

step "Firewall: no SSH from the internet (only through Google's IAP), web ports only if asked"
# Google's default rules open SSH and RDP to the whole internet. Run again at the end, in case they appeared late.
close_default_ports() {
  for rule in default-allow-ssh default-allow-rdp; do
    have gcloud compute firewall-rules describe "$rule" --project "$PROJECT" && run gcloud compute firewall-rules delete "$rule" --project "$PROJECT" --quiet
  done
  return 0
}
close_default_ports
have gcloud compute firewall-rules describe saarthi-allow-iap-ssh --project "$PROJECT" \
  || run gcloud compute firewall-rules create saarthi-allow-iap-ssh --network default --direction INGRESS --action allow \
       --rules tcp:22 --source-ranges 35.235.240.0/20 --target-tags saarthi --project "$PROJECT"
if [ -n "${OPEN_WEB:-}" ]; then
  have gcloud compute firewall-rules describe saarthi-allow-web --project "$PROJECT" \
    || run gcloud compute firewall-rules create saarthi-allow-web --network default --direction INGRESS --action allow \
         --rules tcp:80,tcp:443 --source-ranges 0.0.0.0/0 --target-tags saarthi --project "$PROJECT"
fi
ok

step "A fixed public address"
have gcloud compute addresses describe saarthi-ip --region "$REGION" --project "$PROJECT" \
  || run gcloud compute addresses create saarthi-ip --region "$REGION" --project "$PROJECT"
ok

step "Backup bucket (copies are deleted after 30 days)"
LIFECYCLE="$(mktemp)"
echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":30}}]}' > "$LIFECYCLE"
have gcloud storage buckets describe "gs://$BUCKET" --project "$PROJECT" \
  || run gcloud storage buckets create "gs://$BUCKET" --location "$REGION" --uniform-bucket-level-access --project "$PROJECT"
run gcloud storage buckets update "gs://$BUCKET" --lifecycle-file "$LIFECYCLE" --project "$PROJECT"
run gcloud storage buckets add-iam-policy-binding "gs://$BUCKET" --member "serviceAccount:$VMSA" --role roles/storage.objectCreator --project "$PROJECT"
ok

step "The server (Ubuntu 24.04, 100 GB disk); its start-up script installs Docker and fetches the code"
STARTUP="$HERE/vm_startup.sh"
if [ ! -f "$STARTUP" ]; then
  STARTUP="$(mktemp)"
  run curl -fsSL "https://raw.githubusercontent.com/$REPO/main/ops/gcp/vm_startup.sh" -o "$STARTUP"
fi
if have gcloud compute instances describe "$VM" --zone "$ZONE" --project "$PROJECT"; then
  run gcloud compute instances add-metadata "$VM" --zone "$ZONE" --project "$PROJECT" \
    --metadata "enable-oslogin=TRUE,saarthi-repo=$REPO,saarthi-backup-bucket=$BUCKET" --metadata-from-file "startup-script=$STARTUP"
else
  run gcloud compute instances create "$VM" --zone "$ZONE" --project "$PROJECT" --machine-type "$MACHINE" \
    --image-family ubuntu-2404-lts-amd64 --image-project ubuntu-os-cloud --boot-disk-size 100GB --boot-disk-type pd-balanced \
    --address saarthi-ip --tags saarthi --service-account "$VMSA" --scopes cloud-platform \
    --shielded-secure-boot --shielded-vtpm --shielded-integrity-monitoring \
    --metadata "enable-oslogin=TRUE,saarthi-repo=$REPO,saarthi-backup-bucket=$BUCKET" --metadata-from-file "startup-script=$STARTUP"
fi
ok

step "Waiting for the server to finish installing (up to 10 minutes)"
if [ -n "$DRY_RUN" ]; then
  echo "    + poll the serial console for SAARTHI VM READY"
else
  ready=""
  for _ in $(seq 1 60); do
    if gcloud compute instances get-serial-port-output "$VM" --zone "$ZONE" --project "$PROJECT" 2>/dev/null | grep -q "SAARTHI VM READY"; then ready=1; break; fi
    sleep 10
  done
  [ -n "$ready" ] && ok || echo "    not ready yet; look again in a few minutes with: gcloud compute instances get-serial-port-output $VM --zone $ZONE | tail -30"
fi

close_default_ports

IP="$( [ -n "$DRY_RUN" ] && echo 203.0.113.10 || gcloud compute addresses describe saarthi-ip --region "$REGION" --project "$PROJECT" --format 'value(address)')"
cat <<DONE

Done. Server address: $IP

One value for GitHub (a repository VARIABLE, not a secret):
  Name:  GCP_CONFIG
  Value: $PROJECT:$NUMBER:$ZONE
  Page:  https://github.com/$REPO/settings/variables/actions

Then, in the GitHub app: Actions > provision > "env + weights", then Actions > deploy > force.
DONE
