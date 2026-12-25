# One door for packages: CodeArtifact, with public PyPI behind it.
resource "aws_codeartifact_domain" "this" {
  domain = local.name
}

resource "aws_codeartifact_repository" "pypi" {
  repository  = "pypi"
  description = "The only repository connected to public PyPI"
  domain      = aws_codeartifact_domain.this.domain
  external_connections {
    external_connection_name = "public:pypi"
  }
}

resource "aws_codeartifact_repository" "halcyon" {
  repository  = "halcyon"
  description = "What builds use: our own packages first, then public ones"
  domain      = aws_codeartifact_domain.this.domain
  upstream {
    repository_name = aws_codeartifact_repository.pypi.repository
  }
}
