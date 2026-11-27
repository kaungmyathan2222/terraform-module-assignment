variable "dns_zone_name" {
  description = "Public hosted zone for the customer ALB. Created here; delegate its name servers at the registrar."
  type        = string
  default     = "geo-lab.xyz"
}

variable "dns_record_name" {
  description = "Record in that zone pointing at the customer ALB."
  type        = string
  default     = "banking"
}

variable "instance_profile_name" {
  description = "Pre-existing instance profile with AmazonSSMManagedInstanceCore, attached to all three instances."
  type        = string
  default     = "instanceRole"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "tags" {
  type = map(string)
  default = {
    Environment = "Development"
  }
}
