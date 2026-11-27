output "customer_url" {
  description = "Public entry point."
  value       = "https://${local.customer_fqdn}"
}

output "zone_name_servers" {
  description = "Set these as the domain's name servers at the registrar, or nothing resolves."
  value       = module.customer_dns.name_servers
}

output "alb_dns_names" {
  value = {
    customer  = module.customer.alb_dns_name
    account   = module.account.alb_dns_name
    statement = module.statement.alb_dns_name
  }
}

output "vpc_ids" {
  value = {
    customer  = module.customer.vpc_id
    account   = module.account.vpc_id
    statement = module.statement.vpc_id
  }
}

output "instance_ids" {
  description = "aws ssm start-session --target <id>"
  value = {
    customer  = module.customer.instance_id
    account   = module.account.instance_id
    statement = module.statement.instance_id
  }
}
