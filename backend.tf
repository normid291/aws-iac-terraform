terraform {
  # The state bucket and lock table do not exist until bootstrap/ has been
  # applied, so the backend is configured from a generated file rather than
  # hardcoded here. Run ./bootstrap.sh, which writes backend.hcl.
  backend "s3" {}
}
