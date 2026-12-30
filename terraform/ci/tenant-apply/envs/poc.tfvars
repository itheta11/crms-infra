# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# terraform apply -var-file=envs/poc.tfvars -var-file=../../tenants/envs/poc.guardrails.tfvars.json
aws_profile       = "default"
region            = "us-east-1"
environment       = "poc"
cluster_name      = "crms-eks-poc"
state_bucket      = "crms-eks-tfstate-000000000000-us-east-1"
tenants_state_key = "tenants/poc/terraform.tfstate"

# PLACEHOLDER: replace <repo-id> with the numeric id of your crms-infra repo.
github_sub = "repo:your-org@138891857/crms-infra@<repo-id>:ref:refs/heads/main"
