# IRSA: cada ServiceAccount tem a sua role, e cada role só o que aquele serviço usa. A role do nó não tem
# permissão de aplicação (módulo eks). Nenhum "*" em Action; Resource escopado por ARN ou prefixo.
data "aws_caller_identity" "this" {}
data "aws_region" "this" {}

locals {
  account = data.aws_caller_identity.this.account_id
  region  = data.aws_region.this.region
  # ARNs de tópico e grupo do MSK derivam do ARN do cluster (arn:aws:kafka:r:a:cluster/<nome>/<uuid>).
  msk_id   = join("/", slice(split("/", var.msk_cluster_arn), 1, 3))
  msk_base = "arn:aws:kafka:${local.region}:${local.account}"

  # Kafka por ServiceAccount: só os tópicos que o serviço usa (nomes reais dos repositórios) e os seus grupos
  # de consumo / transactional ids (prefixos).
  kafka = {
    "instapay/payment-service"    = { topics = ["settlement.requests", "settlement.results"], groups = ["payment-service"] }
    "instapay/settlement-service" = { topics = ["settlement.requests", "settlement.results"], groups = ["settlement-service"] }
    "fraudguard/decision-service" = { topics = ["transactions", "rule-sets"], groups = ["fraudguard"] }
    "fraudguard/stream-processor" = { topics = ["transactions", "alerts", "profiles", "fraudguard-stream-*"], groups = ["fraudguard-stream"] }
  }
  kafka_policies = { for sa, k in local.kafka : sa => [
    { Sid = "Connect", Effect = "Allow", Action = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster"], Resource = [var.msk_cluster_arn] },
    {
      Sid      = "Topics", Effect = "Allow"
      Action   = ["kafka-cluster:DescribeTopic", "kafka-cluster:CreateTopic", "kafka-cluster:ReadData", "kafka-cluster:WriteData", "kafka-cluster:DescribeTopicDynamicConfiguration"]
      Resource = [for t in k.topics : "${local.msk_base}:topic/${local.msk_id}/${t}"]
    },
    {
      Sid      = "Groups", Effect = "Allow", Action = ["kafka-cluster:AlterGroup", "kafka-cluster:DescribeGroup"]
      Resource = [for g in k.groups : "${local.msk_base}:group/${local.msk_id}/${g}*"]
    },
    {
      Sid      = "Transactions", Effect = "Allow", Action = ["kafka-cluster:DescribeTransactionalId", "kafka-cluster:AlterTransactionalId"]
      Resource = [for g in k.groups : "${local.msk_base}:transactional-id/${local.msk_id}/${g}*"]
    },
  ] }

  policies = merge(local.kafka_policies, {
    "external-secrets/external-secrets" = [{
      Sid    = "ReadPlatformSecretsOfThisEnv", Effect = "Allow"
      Action = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource = [
        "arn:aws:secretsmanager:${local.region}:${local.account}:secret:platformops/${var.env}/*",
        "arn:aws:secretsmanager:${local.region}:${local.account}:secret:rds!*", # senhas master geridas pelo RDS
      ]
    }]
    "tenanthub/core-service" = [
      { Sid = "ListBucket", Effect = "Allow", Action = ["s3:ListBucket"], Resource = [var.attachments_bucket_arn] },
      { Sid = "Objects", Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"], Resource = ["${var.attachments_bucket_arn}/*"] },
    ]
  })
}

resource "aws_iam_role" "sa" {
  for_each = local.policies
  name     = "${var.name}-${replace(each.key, "/", "-")}"
  # Trust só para aquela ServiceAccount daquele namespace, via OIDC do cluster (sub + aud).
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = var.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${var.oidc_issuer}:sub" = "system:serviceaccount:${split("/", each.key)[0]}:${split("/", each.key)[1]}"
          "${var.oidc_issuer}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })
  max_session_duration = 3600
  tags                 = var.tags
}

resource "aws_iam_role_policy" "sa" {
  for_each = local.policies
  name     = "least-privilege"
  role     = aws_iam_role.sa[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = each.value })
}
