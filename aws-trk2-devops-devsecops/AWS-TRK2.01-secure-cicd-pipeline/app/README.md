# Claims-status API (lab app)

A tiny Halcyon Mutual service that the TRK2.01 pipeline builds, tests and deploys.

- `GET /health` · `GET /version` · `GET /claims/CLM-1001/status`
- `claims_api/VERSION` is the release number the servers report.
- `tests/` run in CodeBuild; a failing test stops the pipeline before any deploy.
- `buildspec.yml` tells CodeBuild what to run; `appspec.yml` and `scripts/` tell CodeDeploy how to install it.

Release history: 1.0.0, the first release through the pipeline.
