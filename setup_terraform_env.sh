#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Terraform dev setup for macOS / Debian/Ubuntu / Codespaces
# - Installs: tfenv + Terraform, Terragrunt, TFLint, tfsec, terraform-docs,
#             pre-commit, direnv, AWS CLI v2, jq, make, unzip, python3-pip
# - Sets up:  pre-commit hooks, .tflint.hcl, .pre-commit-config.yaml,
#             .envrc template for direnv, .terraform-version
# - Idempotent: safe to re-run
# ==============================================================================

TF_VERSION="${TF_VERSION:-1.9.5}"              # 固定したい場合は環境変数で上書き可
TG_VERSION="${TG_VERSION:-v0.67.16}"           # Terragrunt
TERRAFORM_DOCS_VERSION="${TERRAFORM_DOCS_VERSION:-v0.19.0}"

OS="$(uname -s)"
ARCH="$(uname -m)"

is_cmd() { command -v "$1" >/dev/null 2>&1; }

log() { printf "\033[1;36m==> %s\033[0m\n" "$*"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$*" >&2; }
die() { printf "\033[1;31m[err]\033[0m %s\n" "$*" >&2; exit 1; }

# --- Detect package manager ---------------------------------------------------
PM=""
if [[ "$OS" == "Darwin" ]]; then
  PM="brew"
elif [[ -f /etc/debian_version ]]; then
  PM="apt"
else
  warn "Unsupported distro auto-install. Continuing with binary installs where possible."
fi

# --- Base utils ---------------------------------------------------------------
install_base() {
  if [[ "$PM" == "brew" ]]; then
    log "Install base packages via Homebrew"
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || true
    brew update
    brew install jq unzip make python3 pre-commit direnv || true
  elif [[ "$PM" == "apt" ]]; then
    log "Install base packages via apt"
    sudo apt-get update -y
    sudo apt-get install -y jq unzip make python3 python3-pip git curl ca-certificates gnupg direnv
    # pre-commit via pip (apt版が古いことがある)
    pip3 install --user pre-commit
    export PATH="$HOME/.local/bin:$PATH"
  else
    # Fallback: try to ensure essentials exist
    for c in curl jq unzip; do
      is_cmd "$c" || die "Missing $c. Please install it and re-run."
    done
    # pre-commit fallback
    if ! is_cmd pre-commit; then
      pip3 install --user pre-commit || die "Failed to install pre-commit"
      export PATH="$HOME/.local/bin:$PATH"
    fi
    # direnv fallback
    if ! is_cmd direnv; then
      warn "direnv not found; please install manually if needed."
    fi
  fi
}

# --- AWS CLI v2 ---------------------------------------------------------------
install_awscli() {
  if is_cmd aws; then
    log "AWS CLI already installed: $(aws --version 2>&1 | head -1)"
    return
  fi
  log "Installing AWS CLI v2"
  TMP="$(mktemp -d)"
  pushd "$TMP" >/dev/null
  if [[ "$OS" == "Darwin" ]]; then
    curl -fsSLO "https://awscli.amazonaws.com/AWSCLIV2.pkg"
    sudo installer -pkg AWSCLIV2.pkg -target /
  else
    curl -fsSLO "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip"
    unzip awscli-exe-linux-x86_64.zip
    sudo ./aws/install
  fi
  popd >/dev/null
  log "AWS CLI installed: $(aws --version 2>&1 | head -1)"
}

# --- tfenv + Terraform --------------------------------------------------------
install_tfenv_and_terraform() {
  if ! is_cmd git; then die "git is required"; fi
  if [[ ! -d "$HOME/.tfenv" ]]; then
    log "Installing tfenv"
    git clone --depth=1 https://github.com/tfutils/tfenv.git "$HOME/.tfenv"
  else
    log "tfenv already present; updating"
    (cd "$HOME/.tfenv" && git pull --ff-only || true)
  fi

  export PATH="$HOME/.tfenv/bin:$PATH"
  if ! grep -q 'tfenv/bin' <<<"$PATH"; then
    SHELL_RC="${SHELL_RC:-$HOME/.bashrc}"
    [[ -n "${ZSH_VERSION:-}" ]] && SHELL_RC="$HOME/.zshrc"
    if ! grep -q '.tfenv/bin' "$SHELL_RC" 2>/dev/null; then
      echo 'export PATH="$HOME/.tfenv/bin:$PATH"' >> "$SHELL_RC"
      log "Added tfenv to PATH in $SHELL_RC"
    fi
  fi

  log "Installing Terraform ${TF_VERSION}"
  tfenv install "${TF_VERSION}" || true
  tfenv use "${TF_VERSION}"

  # Project-level pin
  if [[ ! -f .terraform-version ]]; then
    echo "${TF_VERSION}" > .terraform-version
  fi

  log "Terraform version: $(terraform version | head -1)"
}

# --- Terragrunt ---------------------------------------------------------------
install_terragrunt() {
  if is_cmd terragrunt; then
    log "Terragrunt already installed: $(terragrunt --version | head -1)"
    return
  fi
  log "Installing Terragrunt ${TG_VERSION}"
  BIN_URL=""
  case "$OS/$ARCH" in
    Darwin/arm64) BIN_URL="https://github.com/gruntwork-io/terragrunt/releases/download/${TG_VERSION}/terragrunt_darwin_arm64" ;;
    Darwin/x86_64) BIN_URL="https://github.com/gruntwork-io/terragrunt/releases/download/${TG_VERSION}/terragrunt_darwin_amd64" ;;
    Linux/arm64|Linux/aarch64) BIN_URL="https://github.com/gruntwork-io/terragrunt/releases/download/${TG_VERSION}/terragrunt_linux_arm64" ;;
    Linux/x86_64|Linux/amd64) BIN_URL="https://github.com/gruntwork-io/terragrunt/releases/download/${TG_VERSION}/terragrunt_linux_amd64" ;;
    *) die "Unsupported OS/ARCH for Terragrunt: $OS/$ARCH" ;;
  esac
  curl -fsSL "$BIN_URL" -o /tmp/terragrunt
  chmod +x /tmp/terragrunt
  sudo mv /tmp/terragrunt /usr/local/bin/terragrunt
  log "Terragrunt installed: $(terragrunt --version | head -1)"
}

# --- TFLint -------------------------------------------------------------------
install_tflint() {
  if is_cmd tflint; then
    log "TFLint already installed: $(tflint --version | head -1)"
    return
  fi
  log "Installing TFLint"
  if [[ "$PM" == "brew" ]]; then
    brew install tflint
  else
    # official install script
    curl -s https://raw.githubusercontent.com/terraform-linters/tflint/master/install_linux.sh | bash
    sudo install -m 755 tflint /usr/local/bin/tflint
    rm -f tflint
  fi
  log "TFLint installed: $(tflint --version | head -1)"
}

# --- tfsec --------------------------------------------------------------------
install_tfsec() {
  if is_cmd tfsec; then
    log "tfsec already installed: $(tfsec --version 2>/dev/null || echo ok)"
    return
  fi
  log "Installing tfsec"
  if [[ "$PM" == "brew" ]]; then
    brew install tfsec
  else
    # aquasecurity/tfsec binary
    case "$OS/$ARCH" in
      Linux/x86_64|Linux/amd64)
        curl -fsSL -o tfsec.tar.gz "https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-linux-amd64.tar.gz"
        ;;
      Linux/arm64|Linux/aarch64)
        curl -fsSL -o tfsec.tar.gz "https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-linux-arm64.tar.gz"
        ;;
      Darwin/x86_64)
        curl -fsSL -o tfsec.tar.gz "https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-darwin-amd64.tar.gz"
        ;;
      Darwin/arm64)
        curl -fsSL -o tfsec.tar.gz "https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-darwin-arm64.tar.gz"
        ;;
      *) die "Unsupported OS/ARCH for tfsec: $OS/$ARCH" ;;
    esac
    tar -xzf tfsec.tar.gz tfsec
    chmod +x tfsec
    sudo mv tfsec /usr/local/bin/tfsec
    rm -f tfsec.tar.gz
  fi
  log "tfsec installed: $(tfsec --version 2>/dev/null || echo ok)"
}

# --- terraform-docs -----------------------------------------------------------
install_terraform_docs() {
  if is_cmd terraform-docs; then
    log "terraform-docs already installed: $(terraform-docs --version | head -1)"
    return
  fi
  log "Installing terraform-docs ${TERRAFORM_DOCS_VERSION}"
  case "$OS/$ARCH" in
    Darwin/arm64)
      curl -fsSL -o terraform-docs.tar.gz "https://github.com/terraform-docs/terraform-docs/releases/download/${TERRAFORM_DOCS_VERSION}/terraform-docs-${TERRAFORM_DOCS_VERSION}-darwin-arm64.tar.gz"
      ;;
    Darwin/x86_64)
      curl -fsSL -o terraform-docs.tar.gz "https://github.com/terraform-docs/terraform-docs/releases/download/${TERRAFORM_DOCS_VERSION}/terraform-docs-${TERRAFORM_DOCS_VERSION}-darwin-amd64.tar.gz"
      ;;
    Linux/arm64|Linux/aarch64)
      curl -fsSL -o terraform-docs.tar.gz "https://github.com/terraform-docs/terraform-docs/releases/download/${TERRAFORM_DOCS_VERSION}/terraform-docs-${TERRAFORM_DOCS_VERSION}-linux-arm64.tar.gz"
      ;;
    Linux/x86_64|Linux/amd64)
      curl -fsSL -o terraform-docs.tar.gz "https://github.com/terraform-docs/terraform-docs/releases/download/${TERRAFORM_DOCS_VERSION}/terraform-docs-${TERRAFORM_DOCS_VERSION}-linux-amd64.tar.gz"
      ;;
    *) die "Unsupported OS/ARCH for terraform-docs: $OS/$ARCH" ;;
  esac
  tar -xzf terraform-docs.tar.gz
  chmod +x terraform-docs
  sudo mv terraform-docs /usr/local/bin/terraform-docs
  rm -f terraform-docs.tar.gz
  log "terraform-docs installed: $(terraform-docs --version | head -1)"
}

# --- dotfiles: pre-commit, tflint, direnv ------------------------------------
write_repo_configs() {
  # .tflint.hcl (AWS ruleset等は必要に応じて追加)
  if [[ ! -f .tflint.hcl ]]; then
    cat > .tflint.hcl <<'HCL'
plugin "aws" {
  enabled = true
  version = "0.30.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
config {
  module = true
}
HCL
    log "Created .tflint.hcl"
  fi

  # .pre-commit-config.yaml
  if [[ ! -f .pre-commit-config.yaml ]]; then
    cat > .pre-commit-config.yaml <<'YAML'
repos:
  - repo: https://github.com/antonbabenko/pre-commit-terraform
    rev: v1.88.0
    hooks:
      - id: terraform_fmt
      - id: terraform_validate
      - id: terraform_tflint
      - id: terraform_tfsec
      - id: terraform_docs
YAML
    log "Created .pre-commit-config.yaml"
  fi

  # direnv
  if [[ ! -f .envrc ]]; then
    cat > .envrc <<'ENVRC'
# direnv template for Terraform
layout python
export AWS_REGION=${AWS_REGION:=ap-northeast-1}
export TF_IN_AUTOMATION=1
export TF_CLI_ARGS_init="-upgrade"
# Uncomment if you use workspaces:
# export TF_WORKSPACE=${TF_WORKSPACE:=default}
# Load AWS profile if needed:
# export AWS_PROFILE=auka_dev
# export AWS_SDK_LOAD_CONFIG=1
ENVRC
    log "Created .envrc (run: direnv allow)"
  fi
}

# --- pre-commit install -------------------------------------------------------
enable_pre_commit() {
  if is_cmd pre-commit; then
    pre-commit install
    log "pre-commit hooks installed"
  else
    warn "pre-commit not found; skip installing hooks"
  fi
}

# --- Summary ------------------------------------------------------------------
summary() {
  cat <<EOF

✅ Setup complete.

Useful next steps:
  1) If you use direnv:     run 'direnv allow'
  2) Configure AWS auth:    aws configure sso    # or 'aws configure'
  3) Verify tools:
       terraform version
       tflint --version
       tfsec --version
       terragrunt --version
       terraform-docs --version
  4) Initialize a repo:
       pre-commit run -a || true
       terraform init

Env variables:
  TF_VERSION=${TF_VERSION}
  TG_VERSION=${TG_VERSION}
  TERRAFORM_DOCS_VERSION=${TERRAFORM_DOCS_VERSION}

Tip for Codespaces:
  - This script is safe to run in postCreateCommand of devcontainer.json.
EOF
}

# --- Run all ------------------------------------------------------------------
install_base
install_awscli
install_tfenv_and_terraform
install_terragrunt
install_tflint
install_tfsec
install_terraform_docs
write_repo_configs
enable_pre_commit
summary
