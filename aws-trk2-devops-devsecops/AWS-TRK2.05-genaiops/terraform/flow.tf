# ---- A Bedrock Flow in front of the agent: triage, then branch. Flows are versioned like prompts.
data "archive_file" "intake" {
  type        = "zip"
  output_path = "${path.module}/.build/intake.zip"
  source_file = "${path.module}/../app/intake/handler.py"
}

resource "aws_iam_role" "intake" {
  name               = "${local.name}-intake"
  assume_role_policy = data.aws_iam_policy_document.assume["lambda"].json
}

resource "aws_iam_role_policy" "intake" {
  name = "call-the-production-agent"
  role = aws_iam_role.intake.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "bedrock-agentcore:InvokeAgentRuntime", Resource = ["${aws_bedrockagentcore_agent_runtime.triage.agent_runtime_arn}", "${aws_bedrockagentcore_agent_runtime.triage.agent_runtime_arn}/*"] },
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.intake.arn}:*" },
  ] })
}

resource "aws_cloudwatch_log_group" "intake" {
  name              = "/aws/lambda/${local.name}-intake"
  retention_in_days = 1
}

resource "aws_lambda_function" "intake" {
  function_name    = "${local.name}-intake"
  role             = aws_iam_role.intake.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.handler"
  filename         = data.archive_file.intake.output_path
  source_code_hash = data.archive_file.intake.output_base64sha256
  timeout          = 90
  environment { variables = { AGENT_ARN = aws_bedrockagentcore_agent_runtime.triage.agent_runtime_arn } }
  depends_on = [aws_cloudwatch_log_group.intake]
}

resource "aws_iam_role" "flow" {
  name               = "${local.name}-flow"
  assume_role_policy = data.aws_iam_policy_document.assume["bedrock"].json
}

resource "aws_iam_role_policy" "flow" {
  name   = "run-the-flow"
  role   = aws_iam_role.flow.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "lambda:InvokeFunction", Resource = aws_lambda_function.intake.arn }] })
}

resource "aws_bedrockagent_flow" "intake" {
  name               = "${local.name}-intake"
  description        = "A claim comes in, the agent routes it, suspicious ones leave by their own door"
  execution_role_arn = aws_iam_role.flow.arn
  definition {
    node {
      name = "Claim"
      type = "Input"
      configuration {
        input {}
      }
      output {
        name = "document"
        type = "String"
      }
    }
    node {
      name = "Triage"
      type = "LambdaFunction"
      configuration {
        lambda_function { lambda_arn = aws_lambda_function.intake.arn }
      }
      input {
        name       = "claim"
        type       = "String"
        expression = "$.data"
      }
      output {
        name = "functionResponse"
        type = "String"
      }
    }
    node {
      name = "Suspicious"
      type = "Condition"
      configuration {
        condition {
          condition {
            name       = "Fraud"
            expression = "route == \"FRAUD_REVIEW\""
          }
          condition { name = "default" }
        }
      }
      input {
        name       = "route"
        type       = "String"
        expression = "$.data"
      }
    }
    node {
      name = "HoldAndCall"
      type = "Output"
      configuration {
        output {}
      }
      input {
        name       = "document"
        type       = "String"
        expression = "$.data"
      }
    }
    node {
      name = "Continue"
      type = "Output"
      configuration {
        output {}
      }
      input {
        name       = "document"
        type       = "String"
        expression = "$.data"
      }
    }
    connection {
      name   = "ClaimToTriage"
      source = "Claim"
      target = "Triage"
      type   = "Data"
      configuration {
        data {
          source_output = "document"
          target_input  = "claim"
        }
      }
    }
    connection {
      name   = "TriageToCondition"
      source = "Triage"
      target = "Suspicious"
      type   = "Data"
      configuration {
        data {
          source_output = "functionResponse"
          target_input  = "route"
        }
      }
    }
    connection {
      name   = "TriageToHold"
      source = "Triage"
      target = "HoldAndCall"
      type   = "Data"
      configuration {
        data {
          source_output = "functionResponse"
          target_input  = "document"
        }
      }
    }
    connection {
      name   = "TriageToContinue"
      source = "Triage"
      target = "Continue"
      type   = "Data"
      configuration {
        data {
          source_output = "functionResponse"
          target_input  = "document"
        }
      }
    }
    connection {
      name   = "FraudDoor"
      source = "Suspicious"
      target = "HoldAndCall"
      type   = "Conditional"
      configuration {
        conditional { condition = "Fraud" }
      }
    }
    connection {
      name   = "NormalDoor"
      source = "Suspicious"
      target = "Continue"
      type   = "Conditional"
      configuration {
        conditional { condition = "default" }
      }
    }
  }
}
