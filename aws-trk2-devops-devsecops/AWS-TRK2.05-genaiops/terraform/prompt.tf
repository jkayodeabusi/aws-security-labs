# The prompt lives outside the code. DRAFT is where people edit; numbered versions never change.
resource "aws_bedrockagent_prompt" "triage" {
  name            = "${local.name}-triage"
  description     = "Routes a claim: fast track, adjuster or fraud review"
  default_variant = "main"
  variant {
    name          = "main"
    template_type = "TEXT"
    model_id      = var.bedrock_model_id
    inference_configuration {
      text {
        temperature = 0
        max_tokens  = 120
      }
    }
    template_configuration {
      text {
        text = file("${path.module}/../prompts/v1.txt")
        input_variable { name = "claim" }
      }
    }
  }
  lifecycle { ignore_changes = [variant] } # after this, lab.py edits the draft like a person would
}
