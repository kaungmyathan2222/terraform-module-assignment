locals {
  prefix  = replace(var.vpc_name, "-vpc", "")
  service = title(var.name)

  tags = merge(var.tags, { Project = local.service })

  # Security group rule keys cannot contain dots or slashes.
  cidr_key = { for c in var.alb_ingress_cidrs : c => replace(replace(c, ".", "_"), "/", "_") }

  # Kept on one line: an empty conditional in a multi-line `docker run` would
  # break the backslash continuation for the last service in the chain.
  upstream_env = var.upstream_url == "" ? "" : "-e UPSTREAM_URIS=\"${var.upstream_url}\""
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.7.3"

  name                 = var.vpc_name
  cidr                 = var.cidr
  azs                  = var.azs
  public_subnets       = var.public_subnets
  public_subnet_names  = [for i in range(length(var.public_subnets)) : format("%s-public-subnet-%02d", local.prefix, i + 1)]
  private_subnets      = var.private_subnets
  private_subnet_names = [for i in range(length(var.private_subnets)) : format("%s-private-subnet-%02d", local.prefix, i + 1)]

  enable_nat_gateway = true
  single_nat_gateway = true

  tags = local.tags
}

# ---------------------------------------------------------------- security groups
# The ALB reaches the instance by CIDR, not by SG reference, so these two module
# calls do not form a cycle.

module "alb_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name        = "${var.name}-alb-sg"
  description = "Security group for ${local.service} ${var.alb_internal ? "internal" : "internet-facing"} ALB"
  vpc_id      = module.vpc.vpc_id

  ingress_rules = merge(
    { for c in var.alb_ingress_cidrs : "http_from_${local.cidr_key[c]}" => {
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      description = "HTTP to ${local.service} ALB"
      cidr_ipv4   = c
    } },
    { for c in(var.certificate_arn == null ? [] : var.alb_ingress_cidrs) : "https_from_${local.cidr_key[c]}" => {
      from_port   = 443
      to_port     = 443
      ip_protocol = "tcp"
      description = "HTTPS to ${local.service} ALB"
      cidr_ipv4   = c
    } },
  )

  egress_rules = {
    app_to_ec2 = {
      from_port   = var.app_port
      to_port     = var.app_port
      ip_protocol = "tcp"
      description = "Application traffic to ${local.service} EC2"
      cidr_ipv4   = var.private_subnets[0]
    }
  }

  tags = merge(local.tags, { Name = "${var.name}-alb-sg" })
}

module "ec2_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name        = "${var.name}-ec2-sg"
  description = "Security group for ${local.service} EC2"
  vpc_id      = module.vpc.vpc_id

  ingress_rules = {
    app_from_alb = {
      from_port                    = var.app_port
      to_port                      = var.app_port
      ip_protocol                  = "tcp"
      description                  = "Application traffic from ${local.service} ALB"
      referenced_security_group_id = module.alb_sg.id
    }
  }

  # Last service in the chain has no downstream, so it just gets allow-all out.
  egress_rules = length(var.app_egress_cidrs) == 0 ? {
    all_outbound = {
      ip_protocol = "-1"
      description = "Allow all outbound traffic"
      cidr_ipv4   = "0.0.0.0/0"
    }
    } : merge(
    { for i, c in var.app_egress_cidrs : "http_to_upstream_alb_${i + 1}" => {
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      description = "HTTP to upstream ALB subnet ${i + 1}"
      cidr_ipv4   = c
    } },
    {
      https_to_internet = {
        from_port   = 443
        to_port     = 443
        ip_protocol = "tcp"
        description = "HTTPS to Internet through NAT Gateway"
        cidr_ipv4   = "0.0.0.0/0"
      }
      http_to_internet = {
        from_port   = 80
        to_port     = 80
        ip_protocol = "tcp"
        description = "HTTP to Internet through NAT Gateway"
        cidr_ipv4   = "0.0.0.0/0"
      }
    },
  )

  tags = merge(local.tags, { Name = "${var.name}-ec2-sg" })
}

# ---------------------------------------------------------------- instance
# Private, no key pair, no inbound :22 — reached through SSM Session Manager
# using the instance profile passed in.

module "ec2" {
  source  = "terraform-aws-modules/ec2-instance/aws"
  version = "6.4.1"

  name = "${var.name}-ec2"

  ami_ssm_parameter    = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
  instance_type        = var.instance_type
  iam_instance_profile = var.instance_profile_name

  subnet_id                   = module.vpc.private_subnets[0]
  associate_public_ip_address = false

  create_security_group  = false
  vpc_security_group_ids = [module.ec2_sg.id]

  root_block_device = {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  user_data = <<-EOF
    #!/bin/bash
    set -eux

    dnf install -y docker
    systemctl enable --now docker

    docker pull ${var.container_image}

    docker run -d --name ${var.name}-service --restart unless-stopped -p ${var.app_port}:${var.app_port} -e LISTEN_ADDR=0.0.0.0:${var.app_port} ${local.upstream_env} -e MESSAGE="${local.service} Service" -e NAME="${local.service}" -e SERVER_TYPE="http" ${var.container_image}
  EOF

  tags = merge(local.tags, { Name = "${var.name}-ec2" })
}

# ---------------------------------------------------------------- load balancer

module "alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "10.5.1"

  name               = var.alb_name
  load_balancer_type = "application"
  internal           = var.alb_internal
  vpc_id             = module.vpc.vpc_id

  create_security_group = false
  security_groups       = [module.alb_sg.id]

  subnets = var.alb_internal ? module.vpc.private_subnets : module.vpc.public_subnets

  target_groups = {
    app = {
      name        = "${var.name}-tg"
      protocol    = "HTTP"
      port        = var.app_port
      target_type = "instance"
      vpc_id      = module.vpc.vpc_id
      target_id   = module.ec2.id

      health_check = {
        enabled             = true
        healthy_threshold   = 3
        unhealthy_threshold = 3
        interval            = 30
        timeout             = 5
        path                = "/"
        port                = "traffic-port"
        protocol            = "HTTP"
        matcher             = "200-399"
      }
    }
  }

  # A plain `cond ? {...} : {...}` will not type-check here: the two listener
  # shapes have different attributes. Filtering each map keeps them apart.
  listeners = merge(
    { for k, v in {
      http = {
        port     = 80
        protocol = "HTTP"
        forward  = { target_group_key = "app" }
      }
    } : k => v if var.certificate_arn == null },
    { for k, v in {
      https = {
        port            = 443
        protocol        = "HTTPS"
        certificate_arn = var.certificate_arn
        forward         = { target_group_key = "app" }
      }
      http_redirect = {
        port     = 80
        protocol = "HTTP"
        redirect = {
          port        = "443"
          protocol    = "HTTPS"
          status_code = "HTTP_301"
        }
      }
    } : k => v if var.certificate_arn != null },
  )

  # Created here, not in the route53 module: the cert needs the zone, and the
  # record needs this alb, so routing it through route53 would be a cycle.
  route53_records = var.route53_zone_id == null ? {} : {
    A = {
      zone_id = var.route53_zone_id
      name    = var.record_fqdn
      type    = "A"
    }
  }

  enable_deletion_protection = false

  tags = merge(local.tags, { Name = var.alb_name })
}
