# Logs: Nginx, Loki and Amazon Managed Grafana

## Architecture

- Nginx writes access and error logs to both the container's standard streams and
  a local UDP syslog endpoint.
- ECS sends the standard streams to CloudWatch Logs. The Fluent Bit sidecar
  receives syslog locally and pushes those records to Loki.
- Loki runs as a separate ECS Fargate service and stores chunks and indexes on
  its local filesystem, with a 30-day Loki retention policy.
- Loki is reachable through an internal Application Load Balancer only from the
  Amazon Managed Grafana workspace VPC security group. The app sends pushes
  through private ECS service discovery (`loki.autoship.local`).

Fargate's local disk is ephemeral: restarting or replacing the Loki task loses
its stored history. CloudWatch remains the durable fallback for Nginx's
standard output and errors.

## First deployment

1. Ensure IAM Identity Center is enabled in `us-east-1`, then apply the
   Terraform in this repository. This creates the ECR
   repositories, ECS services, private Loki endpoint, and managed Grafana
   workspace and its least-privilege workspace role. The first Loki task may
   fail to pull its image until the workflow publishes it.
2. Push the application changes to `main`. The app workflow builds Nginx and
   Fluent Bit, then deploys the app task definition. Changes to `Dockerfile.loki`
   or `loki-config.yaml` run the separate Loki workflow and redeploy only Loki.
3. In Terraform outputs, retrieve `loki_url_for_grafana` and
   `amazon_managed_grafana_url`.

## Add Loki to Amazon Managed Grafana

In the managed Grafana workspace, add a **Loki** data source and set its URL to
the `loki_url_for_grafana` output. Leave authentication disabled; the endpoint
is private and its security group only permits connections from the workspace.
Save and test the data source, then use this LogQL query in Explore:

```logql
{service="autoship_service", source="nginx"}
```

