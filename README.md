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

No outputs are currently declared.

---

## Known issues

- **`prod.tfvars` sets two variables that `variables.tf` does not declare** — `aws_account_id` and `iam_user_arn`. Terraform rejects undeclared variables in a `.tfvars` file, so `terraform apply -var-file=prod.tfvars` fails with *"Value for undeclared variable"*. Either declare them in `variables.tf` or remove them from the `.tfvars`.
- **A live IAM user ARN and AWS account ID are committed** to `prod.tfvars` in a public repository. Neither is a credential, but both are reconnaissance material that narrows an attacker's search. Move them to `TF_VAR_` environment variables or CI secrets and purge them from history.
- **No `aws_auth` role mapping.** Unlike the sibling `my-eks-infra`, nothing maps a CI role into cluster RBAC, so a pipeline cannot reach the API server without additional configuration.
- **`cluster_endpoint_public_access = true`** puts the Kubernetes API on the internet. Constrain it with `cluster_endpoint_public_access_cidrs`.
- **State is local.** No `backend` block is configured, so state is neither shared nor locked. Configure an S3 backend with DynamoDB locking before more than one person runs `apply`.
- **No `required_version` or provider version constraint** at the root, so a future AWS provider major release can break `init` without warning.

---

## Tech stack

Terraform · AWS EKS 1.30 (IRSA) · Amazon VPC · Amazon ECR · `terraform-aws-modules/vpc` 5.1.2 · `terraform-aws-modules/eks` 19.21.0
