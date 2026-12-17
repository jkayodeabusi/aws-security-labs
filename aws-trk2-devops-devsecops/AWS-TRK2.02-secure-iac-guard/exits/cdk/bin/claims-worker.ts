// AWS-TRK2.02 exit 2: the claims worker stack, as an AI coding assistant first wrote it ("bad"),
// half-fixed after the Hook's first verdict ("bucketfixed"), and after both Fix lines were applied ("fixed").
//   npx cdk deploy -c variant=bad         --role-arn <deploy role>   -> blocked by the Guard Hook (the bucket)
//   npx cdk deploy -c variant=bucketfixed --role-arn <deploy role>   -> blocked by the Guard Hook (SSH from the internet)
//   npx cdk deploy -c variant=fixed       --role-arn <deploy role>   -> deploys
// LegacyStackSynthesizer: this app has no assets, so it needs no `cdk bootstrap` (nothing extra left in the account).
import { App, Stack, StackProps, LegacyStackSynthesizer, RemovalPolicy } from "aws-cdk-lib";
import * as ec2 from "aws-cdk-lib/aws-ec2";
import * as s3 from "aws-cdk-lib/aws-s3";
import { Construct } from "constructs";

class ClaimsWorkerStack extends Stack {
  constructor(scope: Construct, id: string, sgFixed: boolean, bucketFixed: boolean, props?: StackProps) {
    super(scope, id, props);

    const vpc = new ec2.Vpc(this, "Vpc", {
      ipAddresses: ec2.IpAddresses.cidr("10.93.0.0/24"),
      maxAzs: 1,
      natGateways: 0,
      subnetConfiguration: [{ name: "private", subnetType: ec2.SubnetType.PRIVATE_ISOLATED }],
    });

    const sg = new ec2.SecurityGroup(this, "WorkerSg", { vpc, description: "claims worker", allowAllOutbound: false });

    if (sgFixed) {
      // Fix (from the Hook): admin access only from Halcyon's office range.
      sg.addIngressRule(ec2.Peer.ipv4("10.60.0.0/24"), ec2.Port.tcp(22), "admin SSH from the office");
    } else {
      // As the AI assistant wrote it: "allow SSH so the team can debug the worker".
      sg.addIngressRule(ec2.Peer.anyIpv4(), ec2.Port.tcp(22), "SSH for debugging");
    }

    new s3.Bucket(this, "ClaimDocuments", {
      removalPolicy: RemovalPolicy.DESTROY,
      encryption: s3.BucketEncryption.S3_MANAGED,
      // As the AI assistant wrote it: "so brokers can open shared links".
      // Fix (from the Hook): block public access on all four settings.
      blockPublicAccess: bucketFixed
        ? s3.BlockPublicAccess.BLOCK_ALL
        : new s3.BlockPublicAccess({ blockPublicAcls: true, ignorePublicAcls: true, blockPublicPolicy: false, restrictPublicBuckets: false }),
    });
  }
}

const app = new App({ analyticsReporting: false });
const variant = app.node.tryGetContext("variant") ?? "bad";
new ClaimsWorkerStack(app, "trk202-claims-worker", variant === "fixed", variant === "fixed" || variant === "bucketfixed", {
  synthesizer: new LegacyStackSynthesizer(),
  description: `AWS-TRK2.02 exit 2: claims worker (${variant})`,
});
