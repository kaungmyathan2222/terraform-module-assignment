# bank platform — 3 services, 3 regions

Three services, one VPC each, one region each, chained `customer → account → statement`.
Every instance is private. The only way in is SSM Session Manager.

![architecture](diagram/architecture.png)

## What it builds

| service | region | VPC | ALB | app |
|---|---|---|---|---|
| customer | ap-southeast-1 | 10.0.0.0/16 | internet-facing, 443 → 9001 | `customer-ec2` |
| account | ap-northeast-1 | 10.1.0.0/16 | internal, 80 → 9002 | `account-ec2` |
| statement | ap-southeast-2 | 10.2.0.0/16 | internal, 80 → 9003 | `statement-ec2` |

Both peerings cross regions, so **every cross-VPC rule is a CIDR block** — security group
references don't work across a region.

![at a glance](diagram/architecture-small.png)

## Layout

```
main.tf                locals, the 3 module calls, route 53 + acm, peering, routes
variables.tf           dns_zone_name, dns_record_name, instance_profile_name, instance_type, tags
outputs.tf  versions.tf
modules/service-stack/ one service: vpc, 2 security groups, instance, alb
```

Registry modules: `vpc 6.7.3` · `security-group 6.0.0` · `ec2-instance 6.4.1` · `alb 10.5.1` ·
`route53 6.5.1` · `acm 6.3.1`. Raw `aws_*`: 2 peering connections, 2 accepters, the peer routes.

## Run it

Two passes — ACM can't validate until the registrar delegates to Route 53.

```bash
terraform init
terraform apply -target=module.customer_dns   # the hosted zone only
terraform output zone_name_servers            # set these 4 at the registrar
dig +short NS geo-lab.xyz                     # wait until AWS answers
terraform apply                               # the rest; cert validates in ~1 min
```

Then `https://banking.geo-lab.xyz`.

## Get a shell

```bash
terraform output instance_ids
aws ssm start-session --target i-0123456789abcdef0 --region ap-southeast-1
```

No key pair, no bastion, nothing listening on `:22`.

## Assumed to exist

- An IAM instance profile named `instanceRole` carrying `AmazonSSMManagedInstanceCore`
  (override with `instance_profile_name`).
- A domain at a registrar you control (`dns_zone_name`, default `geo-lab.xyz`).

## Notes

- One NAT gateway per VPC, ~$33/month each. `user_data` runs `dnf install docker` and pulls
  from Docker Hub, and the SSM agent has to reach AWS — all of that leaves through the NAT.
- `terraform destroy` deletes the hosted zone, so the name servers change and the registrar
  step has to be redone.
- `diagram/*.excalidraw` opens at [excalidraw.com](https://excalidraw.com) to edit the pictures.
