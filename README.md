# bank platform — 3 services, 3 VPCs, one region

Three services, one VPC each, chained `customer → account → statement`. All of it in
`ap-southeast-2`: SCP `p-oc6k2udq` on the lab account denies every other region, so the
three-region version of this cannot be planned, let alone applied.

Every instance is private. The only way in is SSM Session Manager.

![architecture](diagram/architecture.png)

## What it builds

| service | VPC | ALB | app |
|---|---|---|---|
| customer | 10.0.0.0/16 | internet-facing, 443 → 9001 | `customer-ec2` |
| account | 10.1.0.0/16 | internal, 80 → 9002 | `account-ec2` |
| statement | 10.2.0.0/16 | internal, 80 → 9003 | `statement-ec2` |

Both peerings are same-region and same-account, so each one auto-accepts — no accepter
resource. **Every cross-VPC rule is still a CIDR block**: same-region peering would allow
security group references, but CIDRs keep the three stacks identical.

![at a glance](diagram/architecture-small.png)

## Layout

```
main.tf                locals, instance role, the 3 module calls, route 53 + acm, peering, routes
variables.tf           dns_zone_name, dns_record_name, instance_type, tags
outputs.tf  versions.tf
modules/service-stack/ one service: vpc, 2 security groups, instance, alb
```

Registry modules: `vpc 6.7.3` · `security-group 6.0.0` · `ec2-instance 6.4.1` · `alb 10.5.1` ·
`route53 6.5.1` · `acm 6.3.1`. Raw `aws_*`: 2 peering connections and the peer routes.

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
aws ssm start-session --target i-0123456789abcdef0 --region ap-southeast-2
```

No key pair, no bastion, nothing listening on `:22`.

## Assumed to exist

- A domain at a registrar you control (`dns_zone_name`, default `geo-lab.xyz`).
- Three AMIs in `ap-southeast-2` built by [`../../packer-demo`](../../packer-demo), tagged
  `Service=customer-service`, `account-service` and `statement-service`. Each bakes
  fake-service plus a systemd unit named after the service that reads
  `/etc/<service>.env`. `data.aws_ami.service` picks the most recent of each, so a
  Packer rebuild replaces the instances on the next apply.

## Notes

- One NAT gateway per VPC, ~$33/month each, plus 3 ALBs at ~$18 — roughly $0.25/hour for
  the whole stack. Destroy it when you are done looking at it. The app is baked into the
  AMI and fetches nothing at boot, but the SSM agent still has to reach AWS, so the NAT
  stays.
- `terraform destroy` deletes the hosted zone, so the name servers change and the registrar
  step has to be redone.
- `diagram/*.excalidraw` opens at [excalidraw.com](https://excalidraw.com) to edit the pictures.
