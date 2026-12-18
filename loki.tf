# 1. Grupo de logs en CloudWatch para el propio contenedor de Loki
resource "aws_cloudwatch_log_group" "loki_logs" {
  name              = "/ecs/loki"
  retention_in_days = 7
}

# 2. Security Group para abrir el puerto 3100 dentro de tu red
resource "aws_security_group" "loki_sg" {
  name        = "loki-sg"
  description = "Permite trafico al puerto 3100 de Loki"
  vpc_id      = data.aws_vpc.default.id # Si usas una VPC personalizada en main.tf, cambia esto por su ID

  ingress {
    from_port   = 3100
    to_port     = 3100
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"] # Red interna de AWS
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 3. Definición de tarea (Task Definition) de Loki
resource "aws_ecs_task_definition" "loki_task" {
  family                   = "loki-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = "arn:aws:iam::463932053173:role/autoship_task" # Verifica que este sea el nombre de tu rol en main.tf

  container_definitions = jsonencode([
    {
      name      = "loki"
      image     = "grafana/loki:latest"
      essential = true
      command   = ["-config.file=/etc/loki/local-config.yaml"]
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

# 4. Servicio de Loki corriendo en tu cluster imageCluster
resource "aws_ecs_service" "loki_service" {
  name            = "loki_service"
  cluster         = "imageCluster"
  task_definition = aws_ecs_task_definition.loki_task.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = data.aws_subnets.default.ids # Si tienes subnets definidas en main.tf, usa esas variables
    security_groups  = [aws_security_group.loki_sg.id]
    assign_public_ip = true
  }
}

# Datos de red por defecto (borra esto si ya los tienes declarados en main.tf)
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}