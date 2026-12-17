# Cost · AWS-TRK2.02

Expected: **close to $0** for a same-day run. Nothing in this lab runs compute.

| Item | Price | Here |
|---|---|---|
| CloudFormation stacks, StackSets | no charge for AWS resource types | baseline in 2 accounts + test stacks |
| CloudFormation Hooks | no additional charge for managed hooks in the `AWS::*` namespace; custom hooks you author: per handler operation (1,000 free a month) | a few dozen invocations either way |
| S3 | storage + requests | two tiny buckets |
| VPCs, security groups | no charge | created and deleted by the exits |
| Lambda (SAM exit) | free tier | the URL is blocked; the function is rolled back |
| Service Catalog | 1,000 API calls a month free | a handful |
| Bedrock (fix assistant) | per token | one short call, if your quota allows it |

Prices: [CloudFormation](https://aws.amazon.com/cloudformation/pricing/), [Service Catalog](https://aws.amazon.com/servicecatalog/pricing/). Check before quoting. Tear down the same day.
