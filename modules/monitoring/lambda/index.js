const { ECSClient, UpdateServiceCommand } = require("@aws-sdk/client-ecs");
const {
  EC2Client,
  DescribeInstancesCommand,
  CreateTagsCommand,
} = require("@aws-sdk/client-ec2");
const {
  AutoScalingClient,
  DescribeAutoScalingGroupsCommand,
} = require("@aws-sdk/client-auto-scaling");
const { SNSClient, PublishCommand } = require("@aws-sdk/client-sns");

const ecs = new ECSClient({});
const ec2 = new EC2Client({});
const asg = new AutoScalingClient({});
const sns = new SNSClient({});

const SNS_TOPIC_ARN = process.env.SNS_TOPIC_ARN;
const ECS_CLUSTER = process.env.ECS_CLUSTER;
const ECS_SERVICE = process.env.ECS_SERVICE;
const WEB_ASG_NAME = process.env.WEB_ASG_NAME;

exports.handler = async (event) => {
  console.log("Received event:", JSON.stringify(event));

  const alarmName = event.detail.alarmName;
  const alarmState = event.detail.state.value;

  if (alarmState !== "ALARM") {
    console.log(
      `Alarm ${alarmName} is in state ${alarmState}, no action taken.`,
    );
    return;
  }

  let actionTaken = "none";

  if (alarmName.includes("ecs-cpu-high")) {
    // Restart ECS tasks by forcing a new deployment
    await ecs.send(
      new UpdateServiceCommand({
        cluster: ECS_CLUSTER,
        service: ECS_SERVICE,
        forceNewDeployment: true,
      }),
    );
    actionTaken = "Forced new ECS deployment (task restart)";
  } else if (alarmName.includes("error-count-high")) {
    // Tag EC2 web instances as "investigate"
    const asgResult = await asg.send(
      new DescribeAutoScalingGroupsCommand({
        AutoScalingGroupNames: [WEB_ASG_NAME],
      }),
    );
    const instanceIds = asgResult.AutoScalingGroups[0].Instances.map(
      (i) => i.InstanceId,
    );

    if (instanceIds.length > 0) {
      await ec2.send(
        new CreateTagsCommand({
          Resources: instanceIds,
          Tags: [{ Key: "Status", Value: "investigate" }],
        }),
      );
      actionTaken = `Tagged EC2 instances as investigate: ${instanceIds.join(", ")}`;
    }
  } else if (alarmName.includes("alb-5xx-high")) {
    actionTaken = "Notified on-call (no auto-remediation for ALB 5xx)";
  }

  // Always notify on-call via SNS
  await sns.send(
    new PublishCommand({
      TopicArn: SNS_TOPIC_ARN,
      Subject: `ALARM: ${alarmName}`,
      Message: `Alarm "${alarmName}" entered ALARM state.\n\nAction taken: ${actionTaken}`,
    }),
  );

  console.log("Action taken:", actionTaken);
  return { actionTaken };
};
