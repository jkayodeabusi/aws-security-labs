# Created PENDING. A person must finish the GitHub handshake once in the console
# (Developer Tools > Settings > Connections > Update pending connection).
resource "aws_codestarconnections_connection" "github" {
  provider      = aws.tooling
  name          = "${var.name}-github"
  provider_type = "GitHub"
}

# Every build dependency comes through Halcyon's own repository, which caches
# PyPI. The build never names the public index directly.
resource "aws_codeartifact_domain" "halcyon" {
  provider = aws.tooling
  domain   = "${var.name}-packages"
}

resource "aws_codeartifact_repository" "pypi_store" {
  provider    = aws.tooling
  repository  = "pypi-store"
  domain      = aws_codeartifact_domain.halcyon.domain
  description = "Cache of the public PyPI index"
  external_connections { external_connection_name = "public:pypi" }
}

# On destroy, CodeArtifact needs a moment after the downstream repository is
# gone before it lets the upstream one go (409 "used as an upstream" otherwise).
resource "time_sleep" "upstream_release" {
  destroy_duration = "20s"
  depends_on       = [aws_codeartifact_repository.pypi_store]
}

resource "aws_codeartifact_repository" "claims" {
  provider    = aws.tooling
  repository  = "claims"
  domain      = aws_codeartifact_domain.halcyon.domain
  description = "What Halcyon builds pull from"
  upstream { repository_name = aws_codeartifact_repository.pypi_store.repository }
  depends_on = [time_sleep.upstream_release]
}
