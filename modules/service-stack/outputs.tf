output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_route_table_ids" {
  value = module.vpc.public_route_table_ids
}

output "private_route_table_ids" {
  description = "Peer routes are attached to these by the root module."
  value       = module.vpc.private_route_table_ids
}

output "alb_dns_name" {
  value = module.alb.dns_name
}

output "alb_zone_id" {
  value = module.alb.zone_id
}

output "instance_id" {
  value = module.ec2.id
}
