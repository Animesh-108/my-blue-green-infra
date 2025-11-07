variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "EKS cluster name"
  type        = string
  default     = "blue-green-cluster"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "prod"
}
