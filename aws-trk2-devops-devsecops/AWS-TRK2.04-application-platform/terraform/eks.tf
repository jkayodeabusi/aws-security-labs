# Team 4 (data science): a model they host themselves, on Amazon EKS. Behind a cost gate.
locals {
  eks = var.enable_eks ? 1 : 0
  # Which service account gets which role, and what that role may do in the data bucket.
  pods = var.enable_eks ? {
    inference    = { actions = ["s3:GetObject"], prefix = "models" }
    model-loader = { actions = ["s3:PutObject", "s3:AbortMultipartUpload"], prefix = "models" }
    reports      = { actions = ["s3:GetObject"], prefix = "reports" }
  } : {}
}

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

# The first pull of a cached public image imports it, and creates its repository.
resource "aws_iam_role_policy" "node" {
  count = local.eks
  name  = "pull-through-cache"
  role  = aws_iam_role.node[0].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = ["ecr:BatchImportUpstreamImage", "ecr:CreateRepository"],
  Resource = "arn:aws:ecr:${var.region}:${data.aws_caller_identity.me.account_id}:repository/${local.cache_prefix}/*" }] })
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
    tags          = { Name = "${local.name}-node", Episode = "AWS-TRK2.04" }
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
  for_each                    = var.enable_eks ? toset(["vpc-cni", "kube-proxy", "eks-pod-identity-agent"]) : []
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

resource "aws_iam_role" "pod" {
  for_each           = local.pods
  name               = "${local.name}-pod-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod.json
}

resource "aws_iam_role_policy" "pod" {
  for_each = local.pods
  name     = "one-prefix"
  role     = aws_iam_role.pod[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = each.value.actions, Resource = "${aws_s3_bucket.data.arn}/${each.value.prefix}/*" }] })
}

resource "aws_eks_pod_identity_association" "pod" {
  for_each        = local.pods
  cluster_name    = aws_eks_cluster.this[0].name
  namespace       = "claims-ai"
  service_account = each.key
  role_arn        = aws_iam_role.pod[each.key].arn
}
