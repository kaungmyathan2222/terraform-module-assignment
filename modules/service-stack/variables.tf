variable "name" {
  description = "Short service name. Security groups, instance, target group and container are named after it."
  type        = string
}

variable "vpc_name" {
  description = "VPC name. Subnet names are derived from it, e.g. customer-profile-vpc -> customer-profile-public-subnet-01."
  type        = string
}

variable "alb_name" {
  type = string
}

variable "cidr" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "public_subnets" {
  description = "Public subnet CIDRs. The NAT gateway lives in the first one."
  type        = list(string)
}

variable "private_subnets" {
  description = "Private subnet CIDRs. The instance goes in the first one, the ALB spans both."
  type        = list(string)
}

variable "alb_internal" {
  type    = bool
  default = true
}

variable "alb_ingress_cidrs" {
  description = "CIDRs allowed into the ALB on port 80. Cross-VPC callers are CIDRs because SG references do not cross a peering."
  type        = list(string)
}

variable "app_egress_cidrs" {
  description = "Private subnets of the downstream service. Empty means the instance gets a single allow-all egress rule instead."
  type        = list(string)
  default     = []
}

variable "app_port" {
  description = "Port the container listens on and the target group forwards to."
  type        = number
}

variable "upstream_url" {
  description = "Downstream service the container calls. Empty for the last service in the chain."
  type        = string
  default     = ""
}

variable "certificate_arn" {
  description = "ACM certificate. Set it for a 443 listener plus an 80 -> 443 redirect; null leaves a plain 80 listener."
  type        = string
  default     = null
}

variable "route53_zone_id" {
  description = "Zone to create the ALB alias record in. null creates no record."
  type        = string
  default     = null
}

variable "record_fqdn" {
  description = "Name of the ALB alias record, e.g. banking.geo-lab.xyz."
  type        = string
  default     = null
}

variable "instance_profile_name" {
  description = "Pre-existing instance profile granting AmazonSSMManagedInstanceCore. Not created here."
  type        = string
  default     = "instanceRole"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "container_image" {
  type    = string
  default = "nicholasjackson/fake-service:v0.23.1"
}

variable "tags" {
  type    = map(string)
  default = {}
}
