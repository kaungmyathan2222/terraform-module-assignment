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

variable "enable_https" {
  description = "443 listener plus an 80 -> 443 redirect, and the matching ALB ingress. Static, so it can gate map keys."
  type        = bool
  default     = false

  validation {
    condition     = !var.enable_https || var.certificate_arn != null
    error_message = "enable_https needs certificate_arn for the 443 listener."
  }
}

variable "certificate_arn" {
  description = "ACM certificate for the 443 listener. Required when enable_https is set; may be an apply-time value."
  type        = string
  default     = null
}

variable "route53_zone_id" {
  description = "Zone to create the ALB alias record in. Only used when record_fqdn is set; may be an apply-time value."
  type        = string
  default     = null
}

variable "record_fqdn" {
  description = "Alias record name for this ALB, e.g. banking.geo-lab.xyz or account.geo-lab.xyz. null creates no record. Internal ALBs get one too: the record is public but resolves to private IPs, so upstreams can use a stable name."
  type        = string
  default     = null

  validation {
    condition     = var.record_fqdn == null || var.route53_zone_id != null
    error_message = "record_fqdn needs route53_zone_id to say which zone the record goes in."
  }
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

variable "ami" {
  description = "Service AMI built by ../../packer-demo. Its systemd unit must be named <name>-service and read /etc/<name>-service.env."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
