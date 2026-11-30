locals {
  customer_fqdn = "${var.dns_record_name}.${var.dns_zone_name}"

  account_fqdn   = "account.${var.dns_zone_name}"
  statement_fqdn = "statement.${var.dns_zone_name}"

  customer = {
    cidr    = "10.0.0.0/16"
    azs     = ["ap-southeast-2a", "ap-southeast-2b", "ap-southeast-2c"]
    public  = ["10.0.1.0/24", "10.0.2.0/24"]
    private = ["10.0.233.0/24", "10.0.234.0/24"]
  }

  account = {
    cidr    = "10.1.0.0/16"
    azs     = ["ap-southeast-2a", "ap-southeast-2b", "ap-southeast-2c"]
    public  = ["10.1.1.0/24"]
    private = ["10.1.233.0/24", "10.1.234.0/24"]
  }

  statement = {
    cidr    = "10.2.0.0/16"
    azs     = ["ap-southeast-2a", "ap-southeast-2b", "ap-southeast-2c"]
    public  = ["10.2.1.0/24"]
    private = ["10.2.233.0/24", "10.2.234.0/24"]
  }
}

data "aws_ami" "service" {
  for_each = toset(["customer", "account", "statement"])

  owners      = ["self"]
  most_recent = true

  filter {
    name   = "tag:Service"
    values = ["${each.key}-service"]
  }
}

resource "aws_iam_role" "ec2" {
  name = "bank-platform-ec2"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "bank-platform-ec2"
  role = aws_iam_role.ec2.name
  tags = var.tags
}

module "statement" {
  source = "./modules/service-stack"

  name     = "statement"
  vpc_name = "statement-vpc"
  alb_name = "statement-alb"

  cidr            = local.statement.cidr
  azs             = local.statement.azs
  public_subnets  = local.statement.public
  private_subnets = local.statement.private

  alb_internal      = true
  alb_ingress_cidrs = [local.account.private[0]]
  app_port          = 9003

  route53_zone_id = module.customer_dns.id
  record_fqdn     = local.statement_fqdn

  ami                   = data.aws_ami.service["statement"].id
  instance_profile_name = aws_iam_instance_profile.ec2.name
  instance_type         = var.instance_type
  tags                  = var.tags
}

module "account" {
  source = "./modules/service-stack"

  name     = "account"
  vpc_name = "account-vpc"
  alb_name = "account-alb"

  cidr            = local.account.cidr
  azs             = local.account.azs
  public_subnets  = local.account.public
  private_subnets = local.account.private

  alb_internal      = true
  alb_ingress_cidrs = [local.customer.private[0]]
  app_port          = 9002
  app_egress_cidrs  = local.statement.private
  upstream_url      = "http://${local.statement_fqdn}:80"

  route53_zone_id = module.customer_dns.id
  record_fqdn     = local.account_fqdn

  ami                   = data.aws_ami.service["account"].id
  instance_profile_name = aws_iam_instance_profile.ec2.name
  instance_type         = var.instance_type
  tags                  = var.tags
}

module "customer" {
  source = "./modules/service-stack"

  name     = "customer"
  vpc_name = "customer-profile-vpc"
  alb_name = "customer-profile-alb"

  cidr            = local.customer.cidr
  azs             = local.customer.azs
  public_subnets  = local.customer.public
  private_subnets = local.customer.private

  alb_internal      = false
  alb_ingress_cidrs = ["0.0.0.0/0"]
  app_port          = 9001
  app_egress_cidrs  = local.account.private
  upstream_url      = "http://${local.account_fqdn}:80"

  enable_https    = true
  certificate_arn = module.acm.acm_certificate_arn
  route53_zone_id = module.customer_dns.id
  record_fqdn     = local.customer_fqdn

  ami                   = data.aws_ami.service["customer"].id
  instance_profile_name = aws_iam_instance_profile.ec2.name
  instance_type         = var.instance_type
  tags                  = var.tags
}

module "customer_dns" {
  source  = "terraform-aws-modules/route53/aws"
  version = "6.5.1"

  create_zone = true
  name        = var.dns_zone_name

  tags = var.tags
}

module "acm" {
  source  = "terraform-aws-modules/acm/aws"
  version = "6.3.1"

  domain_name         = local.customer_fqdn
  zone_id             = module.customer_dns.id
  validation_method   = "DNS"
  wait_for_validation = true

  tags = var.tags
}

resource "aws_vpc_peering_connection" "customer_to_account" {
  vpc_id      = module.customer.vpc_id
  peer_vpc_id = module.account.vpc_id
  auto_accept = true

  tags = { Name = "customer-profile-to-account" }
}

resource "aws_vpc_peering_connection" "account_to_statement" {
  vpc_id      = module.account.vpc_id
  peer_vpc_id = module.statement.vpc_id
  auto_accept = true

  tags = { Name = "account-to-statement" }
}

locals {
  customer_route_tables = concat(
    module.customer.public_route_table_ids,
    module.customer.private_route_table_ids,
  )
}

resource "aws_route" "customer_to_account" {
  count = length(local.customer_route_tables)

  route_table_id            = local.customer_route_tables[count.index]
  destination_cidr_block    = local.account.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.customer_to_account.id
}

resource "aws_route" "account_to_customer" {
  count = length(module.account.private_route_table_ids)

  route_table_id            = module.account.private_route_table_ids[count.index]
  destination_cidr_block    = local.customer.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.customer_to_account.id
}

resource "aws_route" "account_to_statement" {
  count = length(module.account.private_route_table_ids)

  route_table_id            = module.account.private_route_table_ids[count.index]
  destination_cidr_block    = local.statement.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.account_to_statement.id
}

resource "aws_route" "statement_to_account" {
  count = length(module.statement.private_route_table_ids)

  route_table_id            = module.statement.private_route_table_ids[count.index]
  destination_cidr_block    = local.account.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.account_to_statement.id
}
