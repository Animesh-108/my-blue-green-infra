# my-blue-green-infra

Terraform configuration for the AWS foundation behind a **zero-downtime blue-green deployment pipeline**: an EKS cluster with IRSA enabled, a two-AZ VPC, and three ECR repositories with scan-on-push enabled.

This repository provisions the *platform*. The application, Kubernetes manifests, and the GitHub Actions workflow that performs the blue-green cutover live in [my-full-stack-app](https://github.com/Animesh-108/my-full-stack-app).

---

## What it provisions

```
blue-green-cluster-vpc  (10.0.0.0/16, 2 AZs)
├── private subnets  10.0.1.0/24, 10.0.2.0/24   → EKS worker nodes
├── public  subnets  10.0.3.0/24, 10.0.4.0/24   → load balancers
└── NAT gateway, DNS hostnames enabled

EKS  blue-green-cluster  (Kubernetes 1.30)
└── managed node group "default"
    ├── t3.medium, capacity_type = SPOT
    └── min 1 / desired 2 / max 3

ECR
├── frontend-repo   (scan_on_push)
├── backend-repo    (scan_on_push)
└── db-init-repo    (scan_on_push)
```

---

## Design notes

**Nodes are private.** The node group is attached to `module.vpc.private_subnets`; nothing in the data plane holds a public IP. Egress is through the NAT gateway.

**IRSA is enabled** (`enable_irsa = true`), which provisions an OIDC provider for the cluster. This lets individual service accounts assume scoped IAM roles instead of inheriting the node instance profile — the difference between one pod's compromise being contained and it granting an attacker every permission the node has.

**Images are scanned on push.** All three ECR repositories set `image_scanning_configuration { scan_on_push = true }`, so Amazon ECR runs a CVE scan against every pushed layer. Together with the blue-green rollout in the application repo, a vulnerable image can be caught before it ever receives live traffic.

**Nodes run on Spot capacity** (`capacity_type = "SPOT"`), which cuts cost substantially at the price of two-minute interruption notices. Blue-green tolerates this well, since traffic only moves to a fully-converged green deployment. Switch to `ON_DEMAND` in `main.tf` if you need predictable capacity.

---

## Usage

**Prerequisites** — Terraform ≥ 1.0, AWS credentials, `kubectl`.

```bash
terraform init
terraform plan  -var-file=prod.tfvars
terraform apply -var-file=prod.tfvars
```

Connect to the cluster:

```bash
aws eks update-kubeconfig --region us-east-1 --name blue-green-cluster
kubectl get nodes
```

Authenticate Docker to ECR before pushing images:

```bash
aws ecr get-login-password --region us-east-1 \
  | docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com
```

Tear down:

```bash
terraform destroy -var-file=prod.tfvars
```

> ECR repositories are not created with `force_delete`, so `destroy` will fail while images remain. Empty them first.

---

## Inputs

| Variable | Type | Default | Description |
|---|---|---|---|
| `region` | `string` | `us-east-1` | AWS region; AZs are derived as `<region>a`, `<region>b` |
| `cluster_name` | `string` | `blue-green-cluster` | EKS cluster name; also prefixes the VPC |
| `environment` | `string` | `prod` | Applied as an `Environment` tag on the cluster |

## Outputs

| Output | Description |
|---|---|
| `cluster_name` | EKS cluster name |
| `cluster_endpoint` | EKS API server endpoint |
| `cluster_oidc_issuer_url` | OIDC issuer URL, needed to bind IAM roles to service accounts (IRSA) |
| `vpc_id` | ID of the VPC hosting the cluster |
| `ecr_repository_urls` | Map of `frontend` / `backend` / `db_init` push targets |

---

## Known issues

- **An AWS account ID and IAM user ARN remain in this repository's git history.** They were removed from `prod.tfvars` at HEAD, but earlier commits still contain them. Neither is a credential; both are reconnaissance material. Purging them requires rewriting history.
- **No `aws_auth` role mapping.** Unlike the sibling `my-eks-infra`, nothing maps a CI role into cluster RBAC, so a pipeline cannot reach the API server without additional configuration.
- **`cluster_endpoint_public_access = true`** puts the Kubernetes API on the internet. Constrain it with `cluster_endpoint_public_access_cidrs`.
- **State is local.** No `backend` block is configured, so state is neither shared nor locked. Configure an S3 backend with DynamoDB locking before more than one person runs `apply`.
- **The AWS provider is pinned to `~> 5.0`** because EKS module 19.21.0 emits `elastic_gpu_specifications` and `elastic_inference_accelerator` launch-template blocks that provider 6.x removed. Upgrading the provider requires first upgrading the EKS module to v20+, which also means migrating cluster access from the `aws-auth` ConfigMap to Access Entries.

---

## Tech stack

Terraform · AWS EKS 1.30 (IRSA) · Amazon VPC · Amazon ECR · `terraform-aws-modules/vpc` 5.1.2 · `terraform-aws-modules/eks` 19.21.0
