# Observability as a Service AWS Capstone

## 1. Project overview

This project is a three-tier AWS application built from scratch with Terraform, an EC2 web tier, an ECS Fargate app tier, and an RDS MySQL data tier, with a full observability layer added on top. The scenario behind it is a Kenyan company that needs real visibility into every layer of its infrastructure and an automated response when things break, rather than someone finding out about an outage from a customer complaint. The observability layer covers four areas: centralized logging and metrics collection across all three tiers, distributed tracing with AWS X-Ray, automated CloudWatch alarms wired to a Lambda remediation function, and a single CloudWatch dashboard that brings the key signals together in one place.

## 2. Architecture

The infrastructure sits in a VPC on 10.0.0.0/16, spread across two availability zones, us-east-1a and us-east-1b. Public subnets are 10.0.1.0/24 and 10.0.2.0/24, private subnets are 10.0.11.0/24 and 10.0.12.0/24. A single Internet Gateway handles inbound and outbound internet traffic for the public subnets, and a single NAT Gateway, placed in the first public subnet, gives the private subnets outbound internet access. One NAT Gateway rather than one per AZ was a deliberate cost decision for a capstone project. In production this would be a redundancy gap worth closing.

Request traffic follows this path: internet, public Application Load Balancer, EC2 Auto Scaling Group, internal Application Load Balancer, ECS Fargate service, RDS MySQL. The EC2 tier runs two t3.micro instances on Amazon Linux 2023, each running Nginx as a reverse proxy. Nginx does not run the application itself, it forwards traffic to the internal ALB, which load balances across two ECS Fargate tasks (256 CPU units, 512 MB memory each). Those tasks talk to a single db.t3.medium RDS MySQL instance.

```mermaid
flowchart TD
    client([Internet client])
    igw[Internet Gateway]

    subgraph vpc["VPC 10.0.0.0/16"]
        subgraph pub["Public subnets (10.0.1.0/24, 10.0.2.0/24)"]
            alb["Public ALB<br/>alb_sg: 80 from 0.0.0.0/0"]
            nat[NAT Gateway]
        end

        subgraph priv["Private subnets (10.0.11.0/24, 10.0.12.0/24)"]
            web["EC2 ASG: 2x t3.micro, Nginx reverse proxy<br/>web_sg: 80 from alb_sg"]
            ialb["Internal ALB<br/>internal_alb_sg: 80 from web_sg"]
            ecs["ECS Fargate: 2x tasks, 256 CPU / 512 MB<br/>app + X-Ray daemon sidecar<br/>ecs_sg: 8080 from internal_alb_sg"]
            rds[("RDS MySQL db.t3.medium<br/>rds_sg: 3306 from ecs_sg")]
        end
    end

    client --> igw --> alb --> web --> ialb --> ecs --> rds
    web -.outbound only.-> nat
    ecs -.outbound only.-> nat
    nat --> igw
```

The two-ALB design exists because the capstone scenario calls for a genuine three-tier flow, not a web tier that is a placeholder in front of a service calling Fargate directly. Putting a real EC2 layer with Nginx in front of an internal load balancer, which then fans out to the app tier, reproduces what a real three-tier deployment looks like, and it also means each tier can be secured and monitored on its own terms instead of being lumped together.

Security is enforced with one security group per tier, each trusting only the tier directly in front of it:

| Security group  | Allows from     | Port |
| --------------- | --------------- | ---- |
| alb_sg          | 0.0.0.0/0       | 80   |
| web_sg          | alb_sg          | 80   |
| internal_alb_sg | web_sg          | 80   |
| ecs_sg          | internal_alb_sg | 8080 |
| rds_sg          | ecs_sg          | 3306 |

No tier can be reached by skipping the one in front of it.

The application itself is a small Node.js 24 / Express service with the following routes:

| Route       | Behavior                                          |
| ----------- | ------------------------------------------------- |
| /           | Basic response                                    |
| /api/status | Status check                                      |
| /health     | Answered directly by Nginx, never reaches the app |
| /error      | Returns HTTP 500 on purpose                       |
| /slow       | Runs a MySQL `SELECT SLEEP(3)` against RDS        |
| /cpu-spike  | Busy-loops for 5 seconds                          |

The app is instrumented with the AWS X-Ray SDK, and an X-Ray daemon runs as a sidecar container in the same ECS task to forward trace segments. The Docker image is built and stored in an ECR repository.

Everything is provisioned with Terraform using local state, split into modules: `vpc`, `security-groups`, `rds`, `ecr`, `alb` (reusable for both the public and internal load balancer through an `internal` boolean), `ec2-web`, `ecs`, `log-pipeline`, and `monitoring` (SNS, Lambda, alarms, EventBridge, and the dashboard). Environment-specific configuration lives under `environments/dev`. Secrets, the database password and the alert notification email, are supplied through a gitignored `terraform.tfvars` file and are never committed to the repository.

## 3. Centralized monitoring and logging

The CloudWatch Agent is installed on each EC2 instance through user data at boot. It collects CPU, memory, and disk metrics, and ships Nginx access and error logs to `/ec2/observability-capstone-web/access` and `/ec2/observability-capstone-web/error`.

ECS Fargate tasks send container logs for both the app container and the X-Ray daemon sidecar to `/ecs/observability-capstone-app` using the `awslogs` log driver. Container Insights is enabled on the cluster, which gives CPU and memory visibility at the cluster, service, and task level.

RDS has Enhanced Monitoring enabled at a 60 second interval, and a custom parameter group turns on `general_log`, `slow_query_log`, sets `long_query_time=1`, and sets `log_output=FILE`. Error, general, and slow query logs are exported from RDS to CloudWatch Logs.

One finding is worth stating plainly. MySQL on RDS defaults to writing its general and slow query logs into internal database tables, not to files, and CloudWatch Logs export only reads from log files. Nothing showed up in CloudWatch until `log_output=FILE` was explicitly set in the parameter group, and even after that change was applied, it required an instance reboot to actually take effect. This was despite the parameter group listing "immediate" as the apply method for that parameter.

All six log groups, the two EC2 groups, the ECS app group, and the three RDS log groups, are subscribed to one shared Kinesis Data Firehose delivery stream, which writes into a single S3 bucket with a 90 day lifecycle expiration for long-term storage. A single shared stream was chosen over one stream per source for three reasons: it matches the rubric's language of streaming "all key log groups" into a pipeline, it costs less than running six separate Firehose streams, and the data is still separable afterward because each object in S3 retains its source log group name.

Metrics across all three tiers are standard AWS metrics: EC2 CPU, memory, and disk from the CloudWatch Agent, ECS CPUUtilization and MemoryUtilization from Container Insights, and RDS connections, latency, and Enhanced Monitoring metrics. One custom metric, `AppErrorCount`, is created via a log metric filter on `/ecs/observability-capstone-app` and is the only non-standard metric in the project.

## 4. Auditing and analysis

### CloudWatch Logs Insights

A saved query named `error-spike-detection` runs against `/ecs/observability-capstone-app`:

```
fields @timestamp, @message
| filter @message like /error/
| stats count() as errorCount by bin(1m)
| sort errorCount desc
```

This buckets every log line containing the word "error" into one-minute windows, counts them, and sorts the buckets from highest to lowest, which surfaces the exact minute an error spike occurred. Running this during testing found a spike of 5 errors inside a single one-minute bucket, which matched a controlled burst of requests sent to the `/error` endpoint.

<img src="images/logs-insights-error-spike.png" width="800">

### X-Ray tracing

AWS has folded X-Ray into "CloudWatch Application Signals (APM)" in the console, so trace data now shows up under that section rather than a standalone X-Ray page. The trace map below confirms the request flow from the client through to the application.

<img src="images/xray-trace-map-overview.png" width="800">

The Application Signals services view auto-discovered four services, the internal ALB, the ECS cluster, the EC2 Auto Scaling Group, and a load-balancer-hosted entry, each with its own fault rate.

<img src="images/apm-services-fault-rate.png" width="800">

The internal ALB's own service dashboard shows Requests, Faults, Errors, and Latency p99 metrics.

<img src="images/apm-internal-alb-metrics.png" width="800">

The traces list below shows a `/slow` trace at 200 OK with a duration of roughly 3.01 seconds, confirming that latency is visible end to end, next to an `/error` trace at 500 with a Fault status and a duration of 1ms.

<img src="images/xray-traces-list-slow-and-fault.png" width="800">

Drilling into the fault trace shows the segment timeline for the `/error` request, marked as a Fault with a 500 response code.

<img src="images/xray-fault-trace-detail.png" width="800">

The traffic used to generate this data was a mix of calls to `/api/status`, `/slow`, and `/error`, shown here in the terminal.

<img src="images/traffic-generation-terminal.png" width="800">

### Correlating errors with slow database queries

This section is reported honestly, including the approach that did not work, because that is a real part of the finding.

RDS Performance Insights was the first approach tried, following the rubric's suggestion, using both the console and the AWS CLI (`pi get-resource-metrics`, `pi describe-dimension-keys`). It consistently reported zero database load and zero SQL activity, even while concurrent bursts of requests were being sent to `/slow`, which runs `SELECT SLEEP(3)` against RDS. CloudWatch's `DatabaseConnections` metric showed zero during the same windows.

The root cause is how the app manages connections. It opens a brand new MySQL connection per request and closes it immediately after the 3 second sleep finishes. Performance Insights and CloudWatch's connection metrics sample on a fixed interval of roughly 60 seconds, and a connection that only exists for 3 seconds has a low chance of landing inside that sample window. This is a genuine limitation of Average Active Sessions-based tooling when load is short-lived and synthetic, not a misconfiguration.

To confirm the database side was actually working, the RDS instance's own log files were checked directly with `aws rds describe-db-log-files`, which confirmed the slow query log (`slowquery/mysql-slowquery.log`) was being written with real content.

The correlation itself was done through CloudWatch Logs Insights against the RDS slowquery log group, which showed 31 recorded slow queries with a histogram of spikes lining up with the exact timestamps of the terminal commands that triggered them.

<img src="images/rds-slowquery-log-histogram.png" width="800">
<img src="images/terminal-15x-concurrent-slow-requests.png" width="800">

The evidence for this correlation is the pairing of the terminal execution timestamp with the RDS slow query log timestamp, since Performance Insights did not reliably surface this specific kind of short-lived, synthetic load.

## 5. Automated monitoring and incident response

Three alarms cover the three tiers most likely to fail under load:

| Alarm                                   | Metric                                                                               | Threshold       | Evaluation                            |
| --------------------------------------- | ------------------------------------------------------------------------------------ | --------------- | ------------------------------------- |
| observability-capstone-ecs-cpu-high     | AWS/ECS CPUUtilization                                                               | greater than 80 | 2 consecutive periods of 60 seconds   |
| observability-capstone-alb-5xx-high     | (HTTPCode_Target_5XX_Count / RequestCount) \* 100                                    | greater than 5  | 2 consecutive periods of 60 seconds   |
| observability-capstone-error-count-high | AppErrorCount (log metric filter `?error ?Error` on /ecs/observability-capstone-app) | greater than 10 | within a 300 second (5 minute) window |

The 5xx alarm did not work correctly on the first attempt. It originally used `HTTPCode_ELB_5XX_Count`, which only counts errors the load balancer itself generates, such as no healthy targets or ALB-level timeouts. That metric stayed at zero throughout testing because the `/error` endpoint's 500 response is generated by the backend application and passed through the ALB successfully, it is not a load-balancer-generated error. Switching the metric to `HTTPCode_Target_5XX_Count`, which counts 5xx responses returned by the ALB's registered target, fixed this.

All three alarms route through one EventBridge rule, `observability-capstone-alarm-to-lambda`, filtered to only fire when one of the three alarms enters ALARM state. That rule invokes a single shared Lambda function, `observability-capstone-remediation`, written in Node.js 22 using AWS SDK v3. The Lambda reads the alarm name out of the EventBridge event and branches on it:

- `ecs-cpu-high`: forces a new ECS deployment with `ecs:UpdateService` and `forceNewDeployment`, which is the standard way to restart Fargate tasks since ECS has no direct restart API.
- `error-count-high`: looks up the EC2 instances in the web Auto Scaling Group and tags them `Status=investigate`.
- `alb-5xx-high`: takes no automated remediation action, notify only.

In every case the Lambda publishes a message to an SNS topic, `observability-capstone-alerts`, which has an email subscription, so on-call is notified regardless of which alarm fired or what action was taken.

### Mock failure tests performed

**Test 1: ErrorCount alarm.** 15 requests were sent to `/error` in quick succession. The alarm entered ALARM state, the Lambda ran, tagged both running EC2 web instances with `Status=investigate`, and published to SNS. The tags were confirmed with `aws ec2 describe-tags`, and the notification email arrived as expected.

<img src="images/alarm-error-count-in-alarm-graph.png" width="800">
<img src="images/sns-email-remediation-notification.png" width="800">
<img src="images/terminal-error-burst-and-alarm-check.png" width="800">
<img src="images/lambda-logs-full-remediation-trace.png" width="800">

**Test 2: ALB 5xx alarm.** After fixing the metric issue described above, 30 requests were sent to `/error`. The 5xx error rate hit 71.4% in one minute and 14.28% in the following minute, both above the 5% threshold across the required 2 consecutive periods. The alarm entered ALARM state, the Lambda ran and correctly took the notify-only branch, no EC2 tagging and no ECS restart, and the SNS email confirmed exactly that action was taken.

<img src="images/alarm-5xx-in-alarm-graph-history.png" width="800">
<img src="images/sns-email-5xx-notify-only.png" width="800">
<img src="images/terminal-5xx-burst-command.png" width="800">

**Test 3: ECS CPU alarm.** Load was escalated against `/cpu-spike` in stages: bursts of 15, 20, 40, 60, and 80 concurrent requests, followed by 6 sequential rounds of 30 concurrent requests to sustain load over roughly two minutes. CPU utilization spiked as high as 97.5% on several occasions, confirmed with direct CloudWatch metric queries, but never sustained above the 80% threshold for two full consecutive one-minute periods, so the alarm never entered ALARM state.

<img src="images/terminal-ecs-cpu-sustained-burst.png" width="800">
<img src="images/alarm-ecs-cpu-spikes-not-sustained.png" width="800">

This is reported as an honest finding, not a failure to hide. Under the heaviest concurrent load test, the system began returning 5xx errors before CPU utilization sustained a breach, which suggests that at this task size (256 CPU units, 0.25 vCPU) the ALB, Nginx, and Fargate connection handling saturates before CPU does. In a real under-provisioned service this is arguably the correct order in which to see failure: request-level errors surface before the resource-level metric catches up, meaning the 5xx alarm would likely be the first real signal of trouble in a genuine overload scenario, not the CPU alarm.

## 6. Dashboard

A single CloudWatch dashboard, `observability-capstone-dashboard`, is built entirely in Terraform with four widgets arranged in a 2x2 layout:

1. ALB requests and 5xx errors (RequestCount, HTTPCode_Target_5XX_Count).
2. ECS CPU and memory utilization.
3. RDS connections, read latency, and write latency.
4. A live alarm status overview widget showing all three alarms.

A freshly deployed dashboard shows empty graphs, because a dashboard only displays metric data that already exists, it does not generate any data of its own. The screenshot below is from after all the testing described in this document, so it already contains real historical incident data, including the CPU spikes and 5xx spikes from the mock failure tests above.

<img src="images/full-dashboard-all-widgets-populated.png" width="800">

## 7. Lessons learned and what would be improved

The EC2 web tier should have been part of the design from the very first Terraform module, not retrofitted after the app and data tiers were already built. Reading the capstone scenario line by line before writing any code would have caught the three-tier requirement earlier and avoided rework.

Reusing one security group for two different purposes, the app tier's inbound rule and the internal load balancer's own inbound rule, caused a live 504 Gateway Timeout, because the ports and sources each of those actually needed were different. Every distinct hop in a request chain needs its own security group, even when it feels repetitive to write.

RDS Performance Insights does not support the db.t3.micro or db.t3.small instance classes for MySQL. db.t3.medium was the smallest instance class that actually worked.

MySQL's general and slow query logs default to being written into internal database tables rather than to files, and CloudWatch Logs export only picks up file-based logs. This required an explicit `log_output=FILE` parameter and a database reboot before any log data appeared, despite the parameter being documented as applying immediately.

Performance Insights and CloudWatch's connection metrics sample on a rough 60 second interval and are not reliable for observing short-lived, synthetic load, such as a connection that opens and closes within 3 seconds. Log-based correlation using CloudWatch Logs Insights was a more reliable substitute for this specific case.

AWS's ELB-level and target-level 5xx metrics measure genuinely different things. ELB-level only counts errors the load balancer itself produces, target-level counts errors returned by whatever the load balancer forwarded the request to. Picking the wrong one silently produces an alarm that can never fire, with no error or warning to indicate the mistake.

Sustained load testing showed that this environment's Fargate task size saturates at the connection-handling layer before CPU utilization sustains an 80% breach across two consecutive evaluation periods. That is a realistic and informative finding about how this specific system actually fails under load, not a bug in the alarm configuration.

Database credentials and the alert notification email were kept out of version control entirely through a gitignored `terraform.tfvars` file, following the same pattern used for every secret in this project.
