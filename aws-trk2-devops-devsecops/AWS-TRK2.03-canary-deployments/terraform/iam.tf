data "aws_iam_policy_document" "assume" {
  for_each = toset(["lambda", "codedeploy", "ecs", "ecs-tasks", "ec2", "appconfig", "elasticbeanstalk"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
  }
}
