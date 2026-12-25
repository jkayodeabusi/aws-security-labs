"""Called by Terraform: build one image in CodeBuild and wait for it."""
import sys, time
import boto3
project, repo, tag, folder, model = sys.argv[1:6]
cb = boto3.client("codebuild", region_name=repo.split(".")[3])
for t in range(6):  # a new role can take a few seconds to work
    env = {"REPO": repo, "TAG": tag, "DIR": folder, "MODEL_URL": model}
    b = cb.start_build(projectName=project, environmentVariablesOverride=[{"name": k, "value": v} for k, v in env.items()])["build"]
    while b["buildStatus"] == "IN_PROGRESS":
        time.sleep(8)
        b = cb.batch_get_builds(ids=[b["id"]])["builds"][0]
    if b["buildStatus"] == "SUCCEEDED":
        print(f"{folder}:{tag} built"); break
    print(f"{folder}: {b['buildStatus']}", [p.get("contexts") for p in b["phases"] if p.get("phaseStatus") == "FAILED"]); time.sleep(10)
else:
    sys.exit(1)
