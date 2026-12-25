data "aws_iam_policy_document" "assume" {
  for_each = toset(["lambda", "ecs", "ecs-tasks", "ec2", "codebuild", "eks"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
  }
}

# EKS Pod Identity: one trust policy for every cluster and every pod role.
data "aws_iam_policy_document" "pod" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}
