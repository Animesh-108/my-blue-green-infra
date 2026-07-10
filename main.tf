terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # EKS module 19.x emits launch-template blocks that AWS provider 6.x removed.
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

# -----------------------------
# VPC
# -----------------------------
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "5.1.2"

  name = "${var.cluster_name}-vpc"
  cidr = "10.0.0.0/16"

  azs             = ["${var.region}a", "${var.region}b"]
  private_subnets = ["10.0.1.0/24", "10.0.2.0/24"]
  public_subnets  = ["10.0.3.0/24", "10.0.4.0/24"]

  enable_nat_gateway = true
  enable_dns_hostnames = true

  tags = {
    "Name" = "${var.cluster_name}-vpc"
  }
}

# -----------------------------
# EKS Cluster
# -----------------------------
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "19.21.0"

  cluster_name    = var.cluster_name
  cluster_version = "1.30"
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnets
  enable_irsa     = true

  cluster_endpoint_public_access  = true
  cluster_endpoint_private_access = false

  tags = {
    Environment = var.environment
  }

  # 👇 Add this section
  eks_managed_node_groups = {
    default = {
      desired_size = 2
      min_size     = 1
      max_size     = 3

      instance_types = ["t3.medium"]
      capacity_type  = "SPOT" # use "ON_DEMAND" if you prefer
    }
  }
}



# -----------------------------
# ECR Repositories
# -----------------------------
resource "aws_ecr_repository" "frontend" {
  name = "frontend-repo"
  image_scanning_configuration { scan_on_push = true }
  tags = { Project = "blue-green" }
}

resource "aws_ecr_repository" "backend" {
  name = "backend-repo"
  image_scanning_configuration { scan_on_push = true }
  tags = { Project = "blue-green" }
}

resource "aws_ecr_repository" "db_init" {
  name = "db-init-repo"
  image_scanning_configuration { scan_on_push = true }
  tags = { Project = "blue-green" }
}
