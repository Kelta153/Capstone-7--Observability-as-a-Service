# Amazon Linux 2023 AMI, looked up dynamically so we don't hardcode a region-specific AMI ID
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

# IAM role for EC2 - needed for CloudWatch Agent + SSM (SSM lets us avoid SSH key pairs)
resource "aws_iam_role" "web" {
  name = "${var.project_name}-ec2-web-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.web.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.web.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "web" {
  name = "${var.project_name}-ec2-web-profile"
  role = aws_iam_role.web.name
}

resource "aws_cloudwatch_log_group" "web_access" {
  name              = "/ec2/${var.project_name}-web/access"
  retention_in_days = 14

  tags = {
    Name = "${var.project_name}-web-access-logs"
  }
}

resource "aws_cloudwatch_log_group" "web_error" {
  name              = "/ec2/${var.project_name}-web/error"
  retention_in_days = 14

  tags = {
    Name = "${var.project_name}-web-error-logs"
  }
}

# User data: installs Nginx as reverse proxy + CloudWatch Agent, configured to forward to internal ALB
locals {
  user_data = <<-EOF
    #!/bin/bash
    dnf install -y nginx amazon-cloudwatch-agent

    cat > /etc/nginx/conf.d/proxy.conf <<'NGINX'
    server {
        listen 80;

        location /health {
            return 200 'OK';
            add_header Content-Type text/plain;
        }

        location / {
            proxy_pass http://${var.internal_alb_dns_name};
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        }
    }
    NGINX

    systemctl enable nginx
    systemctl start nginx

    cat > /opt/cloudwatch-agent-config.json <<'CWAGENT'
    {
      "agent": { "metrics_collection_interval": 60 },
      "metrics": {
        "namespace": "${var.project_name}/EC2",
        "metrics_collected": {
          "cpu": { "measurement": ["cpu_usage_idle", "cpu_usage_user", "cpu_usage_system"], "totalcpu": true },
          "mem": { "measurement": ["mem_used_percent"] },
          "disk": { "measurement": ["used_percent"], "resources": ["/"] }
        }
      },
      "logs": {
        "logs_collected": {
          "files": {
            "collect_list": [
              {
                "file_path": "/var/log/nginx/access.log",
                "log_group_name": "/ec2/${var.project_name}-web/access",
                "log_stream_name": "{instance_id}"
              },
              {
                "file_path": "/var/log/nginx/error.log",
                "log_group_name": "/ec2/${var.project_name}-web/error",
                "log_stream_name": "{instance_id}"
              }
            ]
          }
        }
      }
    }
    CWAGENT

    /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
      -a fetch-config -m ec2 -s -c file:/opt/cloudwatch-agent-config.json
  EOF
}

resource "aws_launch_template" "web" {
  name_prefix   = "${var.project_name}-web-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.instance_type

  iam_instance_profile {
    arn = aws_iam_instance_profile.web.arn
  }

  vpc_security_group_ids = [var.web_sg_id]
  user_data               = base64encode(local.user_data)

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.project_name}-web"
    }
  }
}

resource "aws_autoscaling_group" "web" {
  name                = "${var.project_name}-web-asg"
  vpc_zone_identifier = var.public_subnet_ids
  target_group_arns   = [var.target_group_arn]
  min_size            = 2
  max_size            = 2
  desired_capacity    = 2
  health_check_type   = "ELB"

  launch_template {
    id      = aws_launch_template.web.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-web"
    propagate_at_launch = true
  }
}