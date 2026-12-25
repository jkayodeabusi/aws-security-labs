# Who may sign, and with what. A signing profile is the name every verifier trusts.
resource "aws_signer_signing_profile" "images" {
  name_prefix = "halcyon_trk206_images_"
  platform_id = "Notation-OCI-SHA384-ECDSA"
  signature_validity_period {
    type  = "MONTHS"
    value = 6
  }
}

resource "aws_signer_signing_profile" "functions" {
  name_prefix = "halcyon_trk206_functions_"
  platform_id = "AWSLambda-SHA384-ECDSA"
  signature_validity_period {
    type  = "MONTHS"
    value = 6
  }
}

# "app" is covered by the registry's signing rule (scripts/lab.py signing), "sandbox" isn't.
resource "aws_ecr_repository" "this" {
  for_each             = toset(["app", "sandbox"])
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
}

# Lambda refuses code that these profiles didn't sign.
resource "aws_lambda_code_signing_config" "enforce" {
  description = "Only the build's signing profile"
  allowed_publishers {
    signing_profile_version_arns = [aws_signer_signing_profile.functions.version_arn]
  }
  policies {
    untrusted_artifact_on_deployment = "Enforce"
  }
}
