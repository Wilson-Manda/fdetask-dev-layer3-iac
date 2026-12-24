#!/usr/bin/env bash

# Layer 3 CI: Validate FastAPI, package artifact, and upload to S3
# Supports Windows Git Bash and Linux AWS CodeBuild

set -euo pipefail

# ==========================================
# Step 1: Load Configuration
# ==========================================

LAYER3_DIR="$(cd "$(dirname "$0")/.." && pwd)"

source "$LAYER3_DIR/config.env"
source "$LAYER3_DIR/scripts/common.sh"

: "${ARTIFACT_BUCKET:?ARTIFACT_BUCKET required}"

# ==========================================
# Step 2: Generate Release Version
# ==========================================

COMMIT_HASH="$(
  echo "${CODEBUILD_RESOLVED_SOURCE_VERSION:-$(git rev-parse --short HEAD 2>/dev/null || echo local)}" |
  cut -c 1-7
)"

RELEASE_VERSION="${RELEASE_VERSION:-$(date -u +%Y%m%d-%H%M%S)-${COMMIT_HASH}}"

echo "== Validating Layer-3 API Code (Release: $RELEASE_VERSION) =="

# ==========================================
# Step 3: Detect Python
# ==========================================

if command -v python3 >/dev/null 2>&1 && python3 --version >/dev/null 2>&1; then
  PYTHON_CMD="python3"
elif command -v python >/dev/null 2>&1 && python --version >/dev/null 2>&1; then
  PYTHON_CMD="python"
else
  echo "ERROR: Python is not installed or not available in PATH" >&2
  exit 1
fi

echo "Using Python:"
"$PYTHON_CMD" --version

# ==========================================
# Step 4: Create Virtual Environment
# ==========================================

VENV_DIR="$LAYER3_DIR/.venv-api"

"$PYTHON_CMD" -m venv "$VENV_DIR"

# Detect Windows or Linux virtual environment
if [ -f "$VENV_DIR/Scripts/python.exe" ]; then
  VENV_PYTHON="$VENV_DIR/Scripts/python.exe"
elif [ -x "$VENV_DIR/bin/python" ]; then
  VENV_PYTHON="$VENV_DIR/bin/python"
else
  echo "ERROR: Virtual environment Python executable not found" >&2
  exit 1
fi

echo "Virtual environment: $VENV_PYTHON"

# ==========================================
# Step 5: Install Python Dependencies
# ==========================================

echo "== Installing API Dependencies =="

"$VENV_PYTHON" -m pip install --quiet --upgrade pip

"$VENV_PYTHON" -m pip install \
  --quiet \
  -r "$LAYER3_DIR/api/requirements.txt"

# ==========================================
# Step 6: Validate Python Syntax
# ==========================================

echo "== Validating Python Syntax =="

"$VENV_PYTHON" -m py_compile "$LAYER3_DIR/api/app.py"

# ==========================================
# Step 7: Validate FastAPI Routes
# ==========================================

echo "== Validating FastAPI Routes =="

(
  cd "$LAYER3_DIR/api"

  "$VENV_PYTHON" -c "
import app

routes = [route.path for route in app.app.routes]

print('Available API routes:', routes)

assert '/health' in routes, 'Missing /health endpoint'
assert '/api/health' in routes, 'Missing /api/health endpoint'
assert '/api/tasks' in routes, 'Missing /api/tasks endpoint'

print('FastAPI route validation successful')
"
)

# ==========================================
# Step 8: Validate Deployment Scripts
# ==========================================

echo "== Validating Deployment Scripts =="

bash -n \
  "$LAYER3_DIR/deployment/common.sh" \
  "$LAYER3_DIR/deployment/api/deploy.sh"

# ==========================================
# Step 9: Package API Artifact
# ==========================================

echo "== Packaging API Artifact =="

DIST_DIR="$LAYER3_DIR/dist/api"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

(
  cd "$LAYER3_DIR"

  "$VENV_PYTHON" -m zipfile -c \
    "$DIST_DIR/jobportal-api.zip" \
    api/app.py \
    api/requirements.txt \
    api/jobportal-api.service \
    deployment/common.sh \
    deployment/api/deploy.sh
)

# ==========================================
# Step 10: Generate SHA256 Checksum
# ==========================================

echo "== Generating SHA256 Checksum =="

(
  cd "$DIST_DIR"
  write_sha256_checksum jobportal-api.zip > SHA256SUMS
)

# ==========================================
# Step 11: Generate Release Manifest
# ==========================================

echo "== Generating Release Manifest =="

cat > "$DIST_DIR/manifest.json" <<EOF
{
  "component": "api",
  "application": "${APPLICATION}",
  "environment": "${ENVIRONMENT}",
  "version": "${RELEASE_VERSION}",
  "commit": "${COMMIT_HASH}",
  "built_at": "$(date -u +%FT%TZ)"
}
EOF

# ==========================================
# Step 12: Upload Artifact to Amazon S3
# ==========================================

S3_RELEASE_PATH="s3://${ARTIFACT_BUCKET}/${ARTIFACT_PREFIX}/api/releases/${RELEASE_VERSION}"

echo "== Uploading API Artifact to ${S3_RELEASE_PATH}/ =="

aws s3 cp \
  "$DIST_DIR/" \
  "${S3_RELEASE_PATH}/" \
  --recursive \
  --region "$AWS_REGION"

# ==========================================
# Step 13: Update Latest Release
# ==========================================

printf '%s\n' "$RELEASE_VERSION" |
  aws s3 cp \
    - \
    "s3://${ARTIFACT_BUCKET}/${ARTIFACT_PREFIX}/api/LATEST" \
    --region "$AWS_REGION"

echo "=========================================="
echo "API Build Completed Successfully"
echo "Published API release: $RELEASE_VERSION"
echo "=========================================="