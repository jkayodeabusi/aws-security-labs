# The cluster that refuses unsigned images. Behind a cost gate.
resource "aws_iam_role" "cluster" {
  count              = local.eks
  name               = "${local.name}-eks-cluster"
  assume_role_policy = data.aws_iam_policy_document.assume["eks"].json
}

resource "aws_iam_role_policy_attachment" "cluster" {
  count      = local.eks
  role       = aws_iam_role.cluster[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_eks_cluster" "this" {
  count                     = local.eks
  name                      = local.name
  version                   = var.kubernetes_version
  role_arn                  = aws_iam_role.cluster[0].arn
  enabled_cluster_log_types = ["audit", "authenticator"]
  access_config {
    authentication_mode                         = "API" # IAM access entries, no aws-auth ConfigMap
    bootstrap_cluster_creator_admin_permissions = true
  }
  vpc_config {
    subnet_ids              = aws_subnet.public[*].id
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = [var.allowed_cidr]
  }
  depends_on = [aws_iam_role_policy_attachment.cluster, aws_cloudwatch_log_group.eks]
}

resource "aws_cloudwatch_log_group" "eks" {
  count             = local.eks
  name              = "/aws/eks/${local.name}/cluster"
  retention_in_days = 1
}

resource "aws_eks_access_entry" "console" {
  count         = var.enable_eks && var.console_admin_arn != "" ? 1 : 0
  cluster_name  = aws_eks_cluster.this[0].name
  principal_arn = var.console_admin_arn
}

resource "aws_eks_access_policy_association" "console" {
  count         = var.enable_eks && var.console_admin_arn != "" ? 1 : 0
  cluster_name  = aws_eks_cluster.this[0].name
  principal_arn = aws_eks_access_entry.console[0].principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSAdminViewPolicy"
  access_scope { type = "cluster" }
}

resource "aws_iam_role" "node" {
  count              = local.eks
  name               = "${local.name}-eks-node"
  assume_role_policy = data.aws_iam_policy_document.assume["ec2"].json
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each   = var.enable_eks ? toset(["AmazonEKSWorkerNodePolicy", "AmazonEKS_CNI_Policy", "AmazonEC2ContainerRegistryPullOnly"]) : []
  role       = aws_iam_role.node[0].name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_launch_template" "node" {
  count = local.eks
  name  = "${local.name}-eks-node"
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1 # a pod is one hop further away, so it can't borrow the node's role
  }
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${local.name}-node", Episode = "AWS-TRK2.06" }
  }
}

resource "aws_eks_node_group" "this" {
  count           = local.eks
  cluster_name    = aws_eks_cluster.this[0].name
  node_group_name = "general"
  node_role_arn   = aws_iam_role.node[0].arn
  subnet_ids      = aws_subnet.public[*].id
  instance_types  = ["t3.medium"]
  launch_template {
    id      = aws_launch_template.node[0].id
    version = aws_launch_template.node[0].latest_version
  }
  scaling_config {
    min_size     = 2
    max_size     = 2
    desired_size = 2
  }
  depends_on = [aws_iam_role_policy_attachment.node, aws_eks_addon.before_nodes]
}

resource "aws_eks_addon" "before_nodes" {
  for_each                    = var.enable_eks ? toset(["vpc-cni", "kube-proxy"]) : []
  cluster_name                = aws_eks_cluster.this[0].name
  addon_name                  = each.key
  resolve_conflicts_on_create = "OVERWRITE"
  configuration_values        = each.key == "vpc-cni" ? jsonencode({ enableNetworkPolicy = "true" }) : null
}

resource "aws_eks_addon" "coredns" {
  count                       = local.eks
  cluster_name                = aws_eks_cluster.this[0].name
  addon_name                  = "coredns"
  resolve_conflicts_on_create = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.this]
}

# The verifier reads signatures from ECR, and asks Signer whether each one was revoked.
# It gets its role the older way, through the cluster's own identity provider (IAM roles for service accounts).
# EKS Pod Identity is simpler, but the checker's Signer plugin is built on an AWS SDK that is too old for it.
resource "aws_iam_openid_connect_provider" "eks" {
  count          = local.eks
  url            = aws_eks_cluster.this[0].identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "checker" {
  count = local.eks
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks[0].arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${aws_iam_openid_connect_provider.eks[0].url}:sub"
      values   = ["system:serviceaccount:kyverno-notation-aws:kyverno-notation-aws"]
    }
    condition {
      test     = "StringEquals"
      variable = "${aws_iam_openid_connect_provider.eks[0].url}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "verifier" {
  count              = local.eks
  name               = "${local.name}-verifier"
  assume_role_policy = data.aws_iam_policy_document.checker[0].json
}

resource "aws_iam_role_policy" "verifier" {
  count = local.eks
  name  = "read-and-check"
  role  = aws_iam_role.verifier[0].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["ecr:GetAuthorizationToken", "signer:GetRevocationStatus"], Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability", "ecr:DescribeImages", "ecr:ListImages", "ecr:ListImageReferrers"], Resource = [for r in aws_ecr_repository.this : r.arn] },
  ] })
}
