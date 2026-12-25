# ---- The agent: code on AgentCore Runtime, one version per release, one endpoint that customers use
resource "aws_s3_object" "agent" {
  bucket = aws_s3_bucket.data.id
  key    = "agent/agent.zip"
  source = "${path.module}/.build/agent.zip"                     # made by scripts/package.py
  etag   = try(filemd5("${path.module}/.build/agent.zip"), null) # null until package.py has run
}

resource "aws_iam_role" "agent" {
  name               = "${local.name}-agent"
  assume_role_policy = data.aws_iam_policy_document.assume["bedrock-agentcore"].json
}

resource "aws_iam_role_policy" "agent" {
  name = "what-the-agent-may-do"
  role = aws_iam_role.agent.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Sid = "ReadPublishedPrompts", Effect = "Allow", Action = "bedrock:GetPrompt", Resource = "${aws_bedrockagent_prompt.triage.arn}*" },
    { Sid = "AskTheModel", Effect = "Allow", Action = ["sagemaker:InvokeEndpoint"], Resource = "arn:aws:sagemaker:${var.region}:${local.account}:endpoint/${local.name}*" },
    { Sid = "AskBedrock", Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "arn:aws:bedrock:${var.region}::foundation-model/${var.bedrock_model_id}" },
    { Sid = "Remember", Effect = "Allow", Action = ["bedrock-agentcore:CreateEvent", "bedrock-agentcore:ListEvents"], Resource = aws_bedrockagentcore_memory.claims.arn },
    { Sid = "AddReceiptsInASandbox", Effect = "Allow", Action = ["bedrock-agentcore:StartCodeInterpreterSession", "bedrock-agentcore:InvokeCodeInterpreter", "bedrock-agentcore:StopCodeInterpreterSession"],
    Resource = "arn:aws:bedrock-agentcore:${var.region}:aws:code-interpreter/aws.codeinterpreter.v1" },
    { Sid = "OwnCode", Effect = "Allow", Action = "s3:GetObject", Resource = "${aws_s3_bucket.data.arn}/agent/*" },
    { Sid = "Logs", Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams", "logs:DescribeLogGroups"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:*" },
    { Sid = "Metrics", Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*", Condition = { StringEquals = { "cloudwatch:namespace" = "bedrock-agentcore" } } },
  ] })
}

resource "aws_bedrockagentcore_memory" "claims" {
  name                  = "${local.id}_claims"
  description           = "What the agent decided about a claim, for seven days"
  event_expiry_duration = 7
}

resource "aws_bedrockagentcore_agent_runtime" "triage" {
  agent_runtime_name = "${local.id}_triage"
  description        = "Claims triage. Each release is a new version."
  role_arn           = aws_iam_role.agent.arn
  agent_runtime_artifact {
    code_configuration {
      entry_point = ["main.py"]
      runtime     = "PYTHON_3_13"
      code {
        s3 {
          bucket     = aws_s3_bucket.data.id
          prefix     = aws_s3_object.agent.key
          version_id = aws_s3_object.agent.version_id
        }
      }
    }
  }
  network_configuration { network_mode = "PUBLIC" }
  environment_variables = {
    PROMPT_ID      = aws_bedrockagent_prompt.triage.id
    PROMPT_VERSION = "1"
    MODEL_BACKEND  = local.backend
    MODEL_ID       = local.model
    MEMORY_ID      = aws_bedrockagentcore_memory.claims.id
  }
  depends_on = [aws_iam_role_policy.agent]
  lifecycle { ignore_changes = [environment_variables] } # releases change the prompt version
}

resource "aws_bedrockagentcore_agent_runtime_endpoint" "production" {
  name                  = "production"
  description           = "What customers use. Only the pipeline moves it."
  agent_runtime_id      = aws_bedrockagentcore_agent_runtime.triage.agent_runtime_id
  agent_runtime_version = aws_bedrockagentcore_agent_runtime.triage.agent_runtime_version
  lifecycle { ignore_changes = [agent_runtime_version] }
}
