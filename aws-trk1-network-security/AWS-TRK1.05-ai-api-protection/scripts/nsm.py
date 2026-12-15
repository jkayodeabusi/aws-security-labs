"""AWS-TRK1.05 exhibit J · AWS Network Security Manager: one WAF policy, applied centrally.
  python scripts/nsm.py run      AI draft from plain English + rule -> template -> policy -> scope -> deployment
  python scripts/nsm.py status   coverage of the lab's CloudFront distribution
  python scripts/nsm.py delete   remove everything this script created (teardown.sh calls this)
BILLABLE while its resources exist: creating the first resource onboards the account (about $0.35 an hour
per account per Region + $0.004 per protected resource-hour). Run, capture, delete the same hour.
The policy is created with remediation OFF: it reports coverage and doesn't change the distribution's web ACL."""
import json, subprocess, sys, time, uuid
from pathlib import Path

import boto3

HERE = Path(__file__).resolve().parent
TF, EVID = HERE.parent / "terraform", HERE.parent / "evidence"
IDS = EVID / "nsm-ids.json"
nsm = boto3.client("network-security-manager", "us-east-1")
NAME = "obttivityai-trk105"


def out(name):
    return subprocess.run(["terraform", f"-chdir={TF}", "output", "-raw", name], capture_output=True, text=True).stdout.strip()


def save(name, data):
    EVID.mkdir(exist_ok=True)
    (EVID / name).write_text(json.dumps(data, indent=2, default=str), encoding="utf-8")


def run():
    ids = {}
    # 1 · the AI draft, from the CFO's words
    p = "Block any client IP that sends more than 100 requests in 60 seconds to /inference, and block User-Agents containing Scrapy."
    draft = nsm.generate_rule_configuration(prompt=p, ruleFirewallType="WAF", ruleType="INSPECTION")
    save("J-ai-draft-rule.json", {"prompt": p, "generated": json.loads(draft["configuration"]), "description": draft.get("description"),
                                  "note": "Check every ARN in the draft: a placeholder must be replaced by a real rule group before use."})
    print("AI draft:", draft["configuration"][:400])
    # 2 · the rule the policy actually uses: an AWS managed rule group (no placeholders to fill)
    gen = nsm.generate_rule_configuration(prompt="Add the AWS managed rule group AWSManagedRulesKnownBadInputsRuleSet with no overrides.",
                                          ruleFirewallType="WAF", ruleType="INSPECTION")
    cfg = json.loads(gen["configuration"])
    save("J-rule-config.json", cfg)
    try:
        r = nsm.create_rule(clientToken=str(uuid.uuid4()), ruleName=f"{NAME}-known-bad-inputs", firewallType="WAF", ruleType="INSPECTION",
                            configuration=cfg, isPublished=True, ruleDescription="Known bad inputs such as Log4j probes on every AI API")
        ids["rule"] = r["ruleArn"]  # NSM identifiers are ARNs
        t = nsm.create_template(clientToken=str(uuid.uuid4()), templateName=f"{NAME}-ai-api-baseline", firewallType="WAF",
                                associatedRuleList=[{"ruleIdentifier": ids["rule"]}], isPublished=True)
        ids["template"] = t["templateArn"]
        pol = nsm.create_policy(clientToken=str(uuid.uuid4()), policyName=f"{NAME}-ai-apis", priority=1, firewallType="WAF",
                                associatedTemplateAndRuleList=[{"templateIdentifier": ids["template"]}], isPublished=True,
                                policyConfiguration={"remediationEnabled": False, "resourcesCleanUp": True,
                                                     "wafConfig": {"existingCustomerWebACLResolution": "NO_REMEDIATION",
                                                                   "conflictResolution": "MERGE_WHERE_APPLICABLE"}})
        ids["policy"] = pol["policyArn"]
        # accountFilter is for AWS Organizations; a standalone account scopes its own resources.
        sc = nsm.create_scope(clientToken=str(uuid.uuid4()), scopeName=f"{NAME}-ai-api-edges", isPublished=True, scopeConfiguration={
            "resourceScopes": {"AWS::CloudFront::Distribution": {"include": {"expression": {"criteria": {"tags": {"Episode": "AWS-TRK1.05"}}}}}}})
        ids["scope"] = sc["scopeArn"]
        d = nsm.create_deployment(clientToken=str(uuid.uuid4()), deploymentName=f"{NAME}-ai-apis", isPublished=True,
                                  deploymentConfiguration={"enableCrossAccountVisibility": False},
                                  associatedPolicyList=[{"policyIdentifier": ids["policy"]}], associatedScopeList=[{"scopeIdentifier": ids["scope"]}])
        ids["deployment"] = d["deploymentArn"]
        save("J-deployment.json", d)
        print("deployment:", d.get("status"), d.get("warnings"))
    finally:
        save("nsm-ids.json", ids)
    time.sleep(60)
    status()


def status():
    arn = out("cloudfront_arn")
    cov = nsm.list_protected_resource_coverages(resourceArn=arn)
    cov.pop("ResponseMetadata", None)
    save("J-coverage.json", cov)
    print(json.dumps(cov, indent=2, default=str)[:2000])


def delete():
    if not IDS.exists():
        print("nsm.py: nothing to delete")
        return
    ids = json.loads(IDS.read_text())
    for kind, fn, arg in [("deployment", nsm.delete_deployment, "deploymentIdentifier"), ("policy", nsm.delete_policy, "policyIdentifier"),
                          ("scope", nsm.delete_scope, "scopeIdentifier"), ("template", nsm.delete_template, "templateIdentifier"),
                          ("rule", nsm.delete_rule, "ruleIdentifier")]:
        if ids.get(kind):
            for attempt in range(6):
                try:
                    fn(**{arg: ids[kind]})
                    print(f"deleted {kind} {ids[kind]}")
                    break
                except nsm.exceptions.ResourceNotFoundException:
                    break
                except Exception as e:
                    print(f"  {kind}: {type(e).__name__}: {str(e)[:150]} (retrying)")
                    time.sleep(20)
    left = {k: len(getattr(nsm, f"list_{k}")()[k]) for k in ("policies", "rules", "scopes", "templates", "deployments")}
    print("NSM resources left in the account:", left)
    IDS.rename(IDS.with_suffix(".deleted.json"))


if __name__ == "__main__":
    {"run": run, "status": status, "delete": delete}[sys.argv[1] if len(sys.argv) > 1 else "status"]()
