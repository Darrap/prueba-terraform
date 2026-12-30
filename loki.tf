data "aws_caller_identity" "current" {}

resource "aws_ecr_repository" "loki" {
  name                 = "autoship-loki"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_repository" "fluent_bit" {
  name                 = "autoship-fluent-bit"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_cloudwatch_log_group" "autoship" {
  name              = "/ecs/autoship"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "fluent_bit" {
  name              = "/ecs/fluent-bit"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "loki_logs" {
  name              = "/ecs/loki"
  retention_in_days = 7
}

resource "aws_security_group" "loki_sg" {
  name        = "autoship-loki-sg"
  description = "Allow Loki traffic only from the app and private Grafana load balancer"
  vpc_id      = aws_vpc.autoship.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_service_discovery_private_dns_namespace" "autoship" {
  name = "autoship.local"
  vpc  = aws_vpc.autoship.id
}

resource "aws_service_discovery_service" "loki" {
  name = "loki"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.autoship.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

}

resource "aws_ecs_task_definition" "loki_task" {
  family                   = "autoship-loki-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "512"
  memory                   = "1024"
  execution_role_arn       = "arn:aws:iam::463932053173:role/autoship_task"

  container_definitions = jsonencode([
    {
      name      = "loki"
      image     = "${aws_ecr_repository.loki.repository_url}:latest"
      essential = true
      command   = ["-config.file=/etc/loki/config.yaml"]
      portMappings = [
        {
          containerPort = 3100
          hostPort      = 3100
          protocol      = "tcp"
        }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.loki_logs.name
          "awslogs-region"        = "us-east-1"
          "awslogs-stream-prefix" = "ecs"
        }
      }
    }
  ])
}

resource "aws_security_group" "loki_alb_sg" {
  name        = "autoship-loki-alb-sg"
  description = "Allow Loki queries only from the managed Grafana workspace"
  vpc_id      = aws_vpc.autoship.id

}

resource "aws_lb" "loki" {
  name               = "autoship-loki"
  internal           = true
  load_balancer_type = "application"
  subnets            = [aws_subnet.public_subnet1.id, aws_subnet.public_subnet2.id]
  security_groups    = [aws_security_group.loki_alb_sg.id]
}

resource "aws_lb_target_group" "loki" {
  name        = "autoship-loki"
  port        = 3100
  protocol    = "HTTP"
  vpc_id      = aws_vpc.autoship.id
  target_type = "ip"

  health_check {
    path                = "/ready"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "loki" {
  load_balancer_arn = aws_lb.loki.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.loki.arn
  }
}

resource "aws_ecs_service" "loki_service" {
  name            = "loki_service"
  cluster         = aws_ecs_cluster.image_cluster.id
  task_definition = aws_ecs_task_definition.loki_task.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = [aws_subnet.public_subnet1.id, aws_subnet.public_subnet2.id]
    security_groups  = [aws_security_group.loki_sg.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.loki.arn
    container_name   = "loki"
    container_port   = 3100
  }

  service_registries {
    registry_arn   = aws_service_discovery_service.loki.arn
    container_name = "loki"
  }

  depends_on = [aws_lb_listener.loki, aws_iam_role_policy_attachment.ecs_logs]
}

resource "aws_security_group" "grafana_sg" {
  name        = "autoship-grafana-sg"
  description = "Allow managed Grafana to reach the private Loki endpoint"
  vpc_id      = aws_vpc.autoship.id
}

resource "aws_security_group_rule" "loki_from_app" {
  type                     = "ingress"
  description              = "Log pushes from the autoship task"
  from_port                = 3100
  to_port                  = 3100
  protocol                 = "tcp"
  security_group_id        = aws_security_group.loki_sg.id
  source_security_group_id = aws_security_group.ecs_sg.id
}

resource "aws_security_group_rule" "loki_from_alb" {
  type                     = "ingress"
  description              = "Queries and health checks from the Loki load balancer"
  from_port                = 3100
  to_port                  = 3100
  protocol                 = "tcp"
  security_group_id        = aws_security_group.loki_sg.id
  source_security_group_id = aws_security_group.loki_alb_sg.id
}

resource "aws_security_group_rule" "loki_alb_from_grafana" {
  type                     = "ingress"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  security_group_id        = aws_security_group.loki_alb_sg.id
  source_security_group_id = aws_security_group.grafana_sg.id
}

resource "aws_security_group_rule" "loki_alb_to_loki" {
  type                     = "egress"
  from_port                = 3100
  to_port                  = 3100
  protocol                 = "tcp"
  security_group_id        = aws_security_group.loki_alb_sg.id
  source_security_group_id = aws_security_group.loki_sg.id
}

resource "aws_security_group_rule" "grafana_to_loki" {
  type                     = "egress"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  security_group_id        = aws_security_group.grafana_sg.id
  source_security_group_id = aws_security_group.loki_alb_sg.id
}

resource "aws_iam_role" "grafana_workspace" {
  name        = "autoship-grafana-workspace"
  description = "Workspace role for Amazon Managed Grafana to connect to Loki"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "grafana.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_grafana_workspace" "autoship" {
  name                     = "autoship-observability"
  account_access_type      = "CURRENT_ACCOUNT"
  authentication_providers = ["AWS_SSO"]
  permission_type          = "SERVICE_MANAGED"
  role_arn                 = aws_iam_role.grafana_workspace.arn

  vpc_configuration {
    subnet_ids         = [aws_subnet.public_subnet1.id, aws_subnet.public_subnet2.id]
    security_group_ids = [aws_security_group.grafana_sg.id]
  }
}

resource "aws_iam_policy" "observability_deploy" {
  name        = "github-actions-observability-deploy"
  description = "Allow GitHub Actions to publish and redeploy Loki observability images"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart"
        ]
        Resource = [
          aws_ecr_repository.loki.arn,
          aws_ecr_repository.fluent_bit.arn
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["ecs:UpdateService"]
        Resource = "arn:aws:ecs:us-east-1:${data.aws_caller_identity.current.account_id}:service/${aws_ecs_cluster.image_cluster.name}/${aws_ecs_service.loki_service.name}"
      },
      {
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/autoship_task"]
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "ecs-tasks.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "observability_deploy" {
  role       = "github-actions-ecs-role"
  policy_arn = aws_iam_policy.observability_deploy.arn
}

resource "aws_iam_policy" "ecs_logs" {
  name        = "autoship-ecs-cloudwatch-logs"
  description = "Allow ECS tasks to publish container logs to the configured log groups"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogStream",
        "logs:PutLogEvents"
      ]
      Resource = [
        "${aws_cloudwatch_log_group.autoship.arn}:*",
        "${aws_cloudwatch_log_group.fluent_bit.arn}:*",
        "${aws_cloudwatch_log_group.loki_logs.arn}:*"
      ]
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_logs" {
  role       = "autoship_task"
  policy_arn = aws_iam_policy.ecs_logs.arn
}

output "loki_url_for_grafana" {
  description = "Private Loki endpoint to configure as an Amazon Managed Grafana data source"
  value       = "http://${aws_lb.loki.dns_name}"
}

output "amazon_managed_grafana_url" {
  description = "Amazon Managed Grafana workspace URL"
  value       = aws_grafana_workspace.autoship.endpoint
}
