locals {
  customer_fqdn = "${var.dns_record_name}.${var.dns_zone_name}"

  customer = {
    cidr    = "10.0.0.0/16"
    azs     = ["ap-southeast-1a", "ap-southeast-1b", "ap-southeast-1c"]
    public  = ["10.0.1.0/24", "10.0.2.0/24"]
    private = ["10.0.233.0/24", "10.0.234.0/24"]
  }

  account = {
    cidr    = "10.1.0.0/16"
    azs     = ["ap-northeast-1a", "ap-northeast-1c", "ap-northeast-1d"]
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

# The chain is customer -> account -> statement, so the stacks are built in
# reverse: each one needs the DNS name of the ALB in front of the next.

module "statement" {
  source = "./modules/service-stack"

  providers = { aws = aws.sydney }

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

  instance_profile_name = var.instance_profile_name
  instance_type         = var.instance_type
  tags                  = var.tags
}

module "account" {
  source = "./modules/service-stack"

  providers = { aws = aws.tokyo }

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
  upstream_url      = "http://${module.statement.alb_dns_name}:80"

  instance_profile_name = var.instance_profile_name
  instance_type         = var.instance_type
  tags                  = var.tags
}

module "customer" {
  source = "./modules/service-stack"

  providers = { aws = aws.singapore }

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
  upstream_url      = "http://${module.account.alb_dns_name}:80"

  certificate_arn = module.acm.acm_certificate_arn
  route53_zone_id = module.customer_dns.id
  record_fqdn     = local.customer_fqdn

  instance_profile_name = var.instance_profile_name
  instance_type         = var.instance_type
  tags                  = var.tags
}

# ---------------------------------------------------------------- public entry

module "customer_dns" {
  source  = "terraform-aws-modules/route53/aws"
  version = "6.5.1"

  providers = { aws = aws.singapore }

  # The domain is registered elsewhere, so the zone is created here and the
  # registrar is pointed at its name servers. The zone only — the banking
  # record is created by the customer ALB, see modules/service-stack.
  create_zone = true
  name        = var.dns_zone_name

  tags = var.tags
}

# Validated through the zone above, so the first apply needs that zone already
# delegated at the registrar — otherwise this waits, then times out.
module "acm" {
  source  = "terraform-aws-modules/acm/aws"
  version = "6.3.1"

  providers = { aws = aws.singapore }

  domain_name         = local.customer_fqdn
  zone_id             = module.customer_dns.id
  validation_method   = "DNS"
  wait_for_validation = true

  tags = var.tags
}

# ---------------------------------------------------------------- peering
# Both hops cross regions, so each is a requester under one provider plus an
# accepter under the peer's, and the routes wait on the accepter. This is also
# why no security group rule references a group in another VPC: SG references
# do not work across a cross-region peering, so every cross-VPC rule is a CIDR.

resource "aws_vpc_peering_connection" "customer_to_account" {
  provider = aws.singapore

  vpc_id      = module.customer.vpc_id
  peer_vpc_id = module.account.vpc_id
  peer_region = "ap-northeast-1"
  auto_accept = false

  tags = { Name = "customer-profile-to-account" }
}

resource "aws_vpc_peering_connection_accepter" "customer_to_account" {
  provider = aws.tokyo

  vpc_peering_connection_id = aws_vpc_peering_connection.customer_to_account.id
  auto_accept               = true

  tags = { Name = "customer-profile-to-account" }
}

resource "aws_vpc_peering_connection" "account_to_statement" {
  provider = aws.tokyo

  vpc_id      = module.account.vpc_id
  peer_vpc_id = module.statement.vpc_id
  peer_region = "ap-southeast-2"
  auto_accept = false

  tags = { Name = "account-to-statement" }
}

resource "aws_vpc_peering_connection_accepter" "account_to_statement" {
  provider = aws.sydney

  vpc_peering_connection_id = aws_vpc_peering_connection.account_to_statement.id
  auto_accept               = true

  tags = { Name = "account-to-statement" }
}

locals {
  customer_route_tables = concat(
    module.customer.public_route_table_ids,
    module.customer.private_route_table_ids,
  )
}

resource "aws_route" "customer_to_account" {
  provider = aws.singapore
  count    = length(local.customer_route_tables)

  route_table_id            = local.customer_route_tables[count.index]
  destination_cidr_block    = local.account.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.customer_to_account.id

  depends_on = [aws_vpc_peering_connection_accepter.customer_to_account]
}

resource "aws_route" "account_to_customer" {
  provider = aws.tokyo
  count    = length(module.account.private_route_table_ids)

  route_table_id            = module.account.private_route_table_ids[count.index]
  destination_cidr_block    = local.customer.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.customer_to_account.id

  depends_on = [aws_vpc_peering_connection_accepter.customer_to_account]
}

resource "aws_route" "account_to_statement" {
  provider = aws.tokyo
  count    = length(module.account.private_route_table_ids)

  route_table_id            = module.account.private_route_table_ids[count.index]
  destination_cidr_block    = local.statement.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.account_to_statement.id

  depends_on = [aws_vpc_peering_connection_accepter.account_to_statement]
}

resource "aws_route" "statement_to_account" {
  provider = aws.sydney
  count    = length(module.statement.private_route_table_ids)

  route_table_id            = module.statement.private_route_table_ids[count.index]
  destination_cidr_block    = local.account.cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.account_to_statement.id

  depends_on = [aws_vpc_peering_connection_accepter.account_to_statement]
}
