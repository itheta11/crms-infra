################################################################################
# RECONSTRUCTED: original lines 1-15 (this header) were not photographed.
# Monitoring inputs that come from AWS:
#   * the pod identity of the CloudWatch exporter (gitops/bootstrap/cloudwatch-exporter.yaml)
#   * CloudWatch metric filters on the container logs (model gateway, onboarding). Needs the log group of the
#     amazon-cloudwatch-observability add-on, so enable_log_metric_filters can be off for a first apply.
################################################################################

module "cloudwatch_exporter_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                 = "${var.cluster_name}-cloudwatch-exporter"
  attach_custom_policy = true
  policy_statements = [
    {
      sid = "ReadMetrics"
      actions = [
        "cloudwatch:GetMetricData",
        "cloudwatch:GetMetricStatistics",
        "cloudwatch:ListMetrics",
      ]
      resources = ["*"] # CloudWatch metric reads have no resource-level scoping
    },
    {
      sid       = "DiscoverResourcesByTag"
      actions   = ["tag:GetResources"]
      resources = ["*"]
    },
  ]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "monitoring"
      service_account = "cloudwatch-exporter"
    }
  }

  tags = local.tags
}

# RECONSTRUCTED below, cut off at the right edge of the photos: UpstreamServerErrors after "|| $." (the log text for
# "could not be reached" is a guess: check it against the gateway's real log lines), ShipWatchMerged after "* merged",
# ShipWatchTrackerErrors after "*(tri".
locals {
  # Written by the amazon-cloudwatch-observability add-on (Fluent Bit).
  container_log_group = "/aws/containerinsights/${var.cluster_name}/application"

  model_gateway_log_metrics = {
    # Every finished model call (any upstream status).
    UpstreamRequests = "{ $.kubernetes.namespace_name = \"sample-gateway\" && $.log = %\\[llm\\] .* [0-9][0-9][0-9] [0-9]+ms% }"
    # Azure AI Foundry (swccrmspocdevaif) refused the key: 401 / 403.
    FoundryAuthRejected = "{ $.kubernetes.namespace_name = \"sample-gateway\" && $.log = %\\[llm\\] .* 40[13] [0-9]+ms% }"
    # Foundry answered with a server error, or could not be reached at all.
    # (CloudWatch rejects "(" inside a %regex% term, so the OR is done with the JSON pattern's own ( || ).)
    UpstreamServerErrors = "{ $.kubernetes.namespace_name = \"sample-gateway\" && ($.log = %\\[llm\\] .* 5[0-9][0-9] [0-9]+ms% || $.log = \"*[llm] * unreachable*\") }"
  }
}

# WP-28g: Copilot and "merge on GitHub starts the checks" (crms-app-catalogue onboarding-web). Counts only: the log lines
# carry no login or UPN for these metrics, and no dimension is taken from them.
#   [copilot-check] reason=<licensed|no-licence|unknown|not-emu-account> orgs=<n>   (userGithubLive.js, one per real check)
#   [ship-watch] {"mode":…,"checked":…}  one per CronJob run   (server/ship-watch.cjs)
#   [ship-watch] run failed: …           the run itself failed (store down, …)
#   [ship-watch] <repo>#<n> merged → …   a workspace PR merged on GitHub; the App Store checks / next step started
#   [ship-watch] <repo>#<n>: … (tried again next run)   one tracker failed this run
# These use * wildcards, NOT %regex%: CloudWatch allows only 5 metric filters with a regular expression per log group,
# and the 3 sample-gateway filters above already use 3 of them (the first apply of these as %regex% hit
# LimitExceededException). Checked with `aws logs test-metric-filter` against the real lines + near misses
# ("would afterMerge", "no tracker store", other namespaces).
locals {
  onboarding_log_metrics = {
    CopilotCheckLicensed      = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[copilot-check] reason=licensed *\" }"
    CopilotCheckNoLicence     = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[copilot-check] reason=no-licence *\" }"
    CopilotCheckUnknown       = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[copilot-check] reason=unknown *\" }"
    CopilotCheckNotEmuAccount = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[copilot-check] reason=not-emu-account *\" }"
    ShipWatchRuns             = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[ship-watch] {*\" }"
    ShipWatchRunFailed        = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[ship-watch] run failed*\" }"
    ShipWatchMerged           = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[ship-watch] *\" && $.log = \"* merged *\" }"
    ShipWatchTrackerErrors    = "{ $.kubernetes.namespace_name = \"onboarding\" && $.log = \"*[ship-watch] *\" && $.log = \"*(tried again next run)*\" }"
  }
}

resource "aws_cloudwatch_log_metric_filter" "onboarding" {
  for_each = var.enable_log_metric_filters ? local.onboarding_log_metrics : {}

  name           = "${var.cluster_name}-onboarding-${each.key}"
  log_group_name = local.container_log_group
  pattern        = each.value

  metric_transformation {
    name          = each.key
    namespace     = "CRMS/Onboarding"
    value         = "1"
    default_value = "0"
    unit          = "Count"
  }
}

resource "aws_cloudwatch_log_metric_filter" "model_gateway" {
  for_each = var.enable_log_metric_filters ? local.model_gateway_log_metrics : {}

  name           = "${var.cluster_name}-sample-gateway-${each.key}"
  log_group_name = local.container_log_group
  pattern        = each.value

  metric_transformation {
    name          = each.key
    namespace     = "CRMS/ModelGateway"
    value         = "1"
    default_value = "0"
    unit          = "Count"
  }
}
# RECONSTRUCTED: the end of this file (original line 118 on) was not photographed.
